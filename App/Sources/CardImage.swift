import BinderCore
import SwiftUI
import UIKit

/// 카드 이미지를 메모리와 기기(Caches)에 저장해 두고, 한 번 본 이미지는 오프라인에서도 보여 줍니다.
actor ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSURL, UIImage>()
    private var running: [URL: Task<UIImage?, Never>] = [:]
    private let folder: URL
    private let session: URLSession

    init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CardImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.countLimit = 300
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 25
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration)
    }

    /// 마지막으로 실패한 이유 (주소별). 확대 화면에 보여 줍니다.
    private(set) var failures: [URL: String] = [:]

    func failure(for url: URL) -> String? { failures[url] }

    /// 주소를 차례로 시도해 처음 받아진 이미지를 돌려줍니다.
    func image(from urls: [URL]) async -> UIImage? {
        for url in urls {
            if let image = await image(for: url) { return image }
        }
        return nil
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        if let task = running[url] { return await task.value }
        let file = folder.appendingPathComponent(Self.fileName(for: url))
        let session = session
        let task = Task<UIImage?, Never> {
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                return image.preparingForDisplay() ?? image
            }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(from: url)
            } catch {
                await self.record(url, (error as? URLError).map { "네트워크 오류 \($0.code.rawValue)" } ?? "네트워크 오류")
                return nil
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                await self.record(url, "HTTP \(status)")
                return nil
            }
            guard let image = UIImage(data: data) else {
                await self.record(url, "이미지 형식 오류")
                return nil
            }
            try? data.write(to: file, options: .atomic)
            return image.preparingForDisplay() ?? image
        }
        running[url] = task
        let image = await task.value
        running[url] = nil
        if image != nil { failures[url] = nil }
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    private func record(_ url: URL, _ reason: String) {
        failures[url] = reason
    }

    private static func fileName(for url: URL) -> String {
        let host = url.host ?? ""
        return ([host] + url.path.split(separator: "/").suffix(3).map(String.init)).joined(separator: "_")
    }
}

/// 카드 한 장의 이미지. TCGdex, Bulbapedia 순서로 받아 보고, 모두 실패하면 카드 번호를 보여 줍니다.
struct CardImage: View {
    let id: String
    let card: CardInfo?
    var large = false
    /// 모두 실패했을 때 이유를 알려 줍니다 (확대 화면용).
    var onFailure: ((String) -> Void)?
    @State private var image: UIImage?
    @State private var failed = false

    private var urls: [URL] { card?.imageURLs(id: id, large: large) ?? [] }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: large ? 16 : 7, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                    .overlay {
                        if urls.isEmpty || failed {
                            VStack(spacing: 4) {
                                PokeBall(filled: false, size: large ? 44 : 22, background: .clear)
                                Text(CardTile.label(id))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            ProgressView()
                        }
                    }
            }
        }
        .aspectRatio(605.0 / 846.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: large ? 16 : 7, style: .continuous))
        .task(id: urls) {
            guard !urls.isEmpty else { return }
            failed = false
            let loaded = await ImageStore.shared.image(from: urls)
            if Task.isCancelled { return }
            image = loaded
            failed = loaded == nil
            if loaded == nil, let onFailure {
                var reasons: [String] = []
                for url in urls {
                    reasons.append("\(url.host ?? ""): \(await ImageStore.shared.failure(for: url) ?? "실패")")
                }
                onFailure(reasons.joined(separator: "\n"))
            }
        }
        .accessibilityLabel(card?.name ?? id)
    }
}

/// 앱에 들어 있는 보상 아이콘.
enum RewardIcons {
    private static var cache: [String: UIImage] = [:]

    static func image(_ name: String) -> UIImage? {
        if let image = cache[name] { return image }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path)
        else { return nil }
        cache[name] = image
        return image
    }
}

/// 보상 하나: 아이콘(없으면 기호)과 개수.
struct RewardIcon: View {
    @EnvironmentObject private var store: MissionStore
    let reward: Reward
    var size: CGFloat = 26

    var body: some View {
        Group {
            if let card = reward.card {
                CardImage(id: card, card: store.catalog.card(card))
                    .frame(height: size * 1.3)
            } else if let icon = reward.icon, let image = RewardIcons.image(icon) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "gift.fill")
                    .font(.system(size: size * 0.7))
                    .foregroundStyle(Color.pokeRed)
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 목록 행에 들어가는 보상 줄: 아이콘 ×개수.
struct RewardStrip: View {
    let rewards: [Reward]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(rewards.enumerated()), id: \.offset) { item in
                HStack(spacing: 2) {
                    RewardIcon(reward: item.element, size: 22)
                    if let num = item.element.num {
                        Text("×\(num.formatted())")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("보상: " + rewards.map { r in r.num.map { "\(r.label) \($0)개" } ?? r.label }.joined(separator: ", "))
    }
}
