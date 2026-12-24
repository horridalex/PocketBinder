import BinderCore
import ImageIO
import SwiftUI
import UIKit

/// 카드 이미지 보관소. 목록용 이미지는 작게 줄여 기기(Caches)에 저장하고, 확대용 큰 이미지는 저장하지 않습니다.
/// 저장한 이미지가 200MB를 넘으면 오래 안 본 것부터 지웁니다.
actor ImageStore {
    static let shared = ImageStore()

    struct Loaded {
        var image: UIImage?
        /// 새로 저장한 크기.
        var saved = 0
        /// 실패한 이유 (확대 화면에 보여 줍니다).
        var reasons: [String] = []
    }

    private struct Job {
        let token = UUID()
        let task: Task<Loaded, Never>
        var waiters = 0
    }

    private static let limit = 200_000_000
    private static let trimmed = 160_000_000
    /// 이보다 작게 받아진 이미지는 그대로, 크면 줄여서 저장합니다.
    private static let smallEnough = 45_000
    private static let thumbnailPixels = 448

    private let memory = NSCache<NSString, UIImage>()
    private var jobs: [String: Job] = [:]
    private var used: Int?
    private let folder: URL
    private let session: URLSession

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        folder = caches.appendingPathComponent("CardThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.totalCostLimit = 80_000_000
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 25
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        // 3.10까지는 원본 크기 그대로 이 폴더에 쌓였습니다.
        let old = caches.appendingPathComponent("CardImages", isDirectory: true)
        Task.detached(priority: .background) { try? FileManager.default.removeItem(at: old) }
    }

    // MARK: 목록용

    /// 저장해 둔 이미지, 없으면 주소를 차례로 시도해 받은 이미지. 기다리는 화면이 모두 사라지면 받기를 멈춥니다.
    func thumbnail(id: String, urls: [URL]) async -> Loaded {
        if let cached = memory.object(forKey: id as NSString) { return Loaded(image: cached) }
        let file = self.file(id)
        let session = session
        var job = jobs[id] ?? Job(task: Task.detached(priority: .userInitiated) {
            await Self.loadThumbnail(file: file, urls: urls, session: session)
        })
        job.waiters += 1
        jobs[id] = job
        let token = job.token
        let task = job.task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.leave(id, token) }
        }
        if jobs[id]?.token == token {
            jobs[id] = nil
            if let image = result.image { remember(image, id) }
            if result.saved > 0 { grow(result.saved) }
        }
        return result
    }

    /// 이미 저장된 목록용 이미지. 큰 이미지를 받는 동안 먼저 보여 줍니다.
    func saved(id: String) async -> UIImage? {
        if let cached = memory.object(forKey: id as NSString) { return cached }
        let file = self.file(id)
        return await Task.detached { Self.read(file) }.value
    }

    private func leave(_ id: String, _ token: UUID) {
        guard var job = jobs[id], job.token == token else { return }
        job.waiters -= 1
        if job.waiters <= 0 {
            job.task.cancel()
            jobs[id] = nil
        } else {
            jobs[id] = job
        }
    }

    private func remember(_ image: UIImage, _ key: String) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        memory.setObject(image, forKey: key as NSString, cost: Int(pixels) * 4)
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".img") }

    private static func read(_ file: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: file), let image = UIImage(data: data) else { return nil }
        // 오래 안 본 것부터 지울 수 있게 본 시각을 남깁니다.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return image.preparingForDisplay() ?? image
    }

    private static func loadThumbnail(file: URL, urls: [URL], session: URLSession) async -> Loaded {
        if let image = read(file) { return Loaded(image: image) }
        var result = Loaded()
        for url in urls {
            if Task.isCancelled { break }
            do {
                let data = try await download(url, session)
                let small = data.count <= smallEnough ? data : (shrink(data) ?? data)
                guard let image = UIImage(data: small) else { throw Failure("이미지 형식 오류") }
                if (try? small.write(to: file, options: .atomic)) != nil { result.saved = small.count }
                result.image = image.preparingForDisplay() ?? image
                return result
            } catch {
                result.reasons.append("\(url.host ?? ""): \(describe(error))")
            }
        }
        return result
    }

    /// 긴 변을 448픽셀로 줄인 JPEG (한 장에 30KB 안팎).
    private static func shrink(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixels,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let size = CGSize(width: small.width, height: small.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.75) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: small).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: 확대용

    /// 큰 이미지. 기기에 저장하지 않습니다.
    func full(urls: [URL]) async -> Loaded {
        var result = Loaded()
        for url in urls {
            if let cached = memory.object(forKey: url.absoluteString as NSString) { return Loaded(image: cached) }
            if Task.isCancelled { break }
            do {
                let data = try await Self.download(url, session)
                let decoded = await Task.detached { () -> UIImage? in
                    UIImage(data: data).map { $0.preparingForDisplay() ?? $0 }
                }.value
                guard let decoded else { throw Failure("이미지 형식 오류") }
                remember(decoded, url.absoluteString)
                result.image = decoded
                return result
            } catch {
                result.reasons.append("\(url.host ?? ""): \(Self.describe(error))")
            }
        }
        return result
    }

    // MARK: 받기

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    private static func download(_ url: URL, _ session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure("HTTP \(status)") }
        return data
    }

    private static func describe(_ error: Error) -> String {
        if let failure = error as? Failure { return failure.message }
        if let error = error as? URLError { return "네트워크 오류 \(error.code.rawValue)" }
        return "실패"
    }

    // MARK: 저장 공간

    /// 저장된 이미지의 전체 크기(바이트).
    func usage() -> Int {
        let total = files().reduce(0) { $0 + $1.size }
        used = total
        return total
    }

    func clear() {
        for file in files() { try? FileManager.default.removeItem(at: file.url) }
        memory.removeAllObjects()
        used = 0
    }

    private func grow(_ bytes: Int) {
        let total = used.map { $0 + bytes } ?? usage()
        used = total
        guard total > Self.limit else { return }
        var left = usage()
        for file in files().sorted(by: { $0.date < $1.date }) {
            if left <= Self.trimmed { break }
            if (try? FileManager.default.removeItem(at: file.url)) != nil { left -= file.size }
        }
        used = left
    }

    private func files() -> [(url: URL, size: Int, date: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }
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
        .task(id: id) { await load() }
        // 도감은 카드가 수천 장이라 화면에서 벗어난 이미지는 놓아 줍니다.
        .onDisappear { if !large { image = nil } }
        .accessibilityLabel(card?.name ?? id)
    }

    private func load() async {
        guard !urls.isEmpty else { return }
        failed = false
        if large, let small = await ImageStore.shared.saved(id: id), !Task.isCancelled { image = small }
        let result = large ? await ImageStore.shared.full(urls: urls)
                           : await ImageStore.shared.thumbnail(id: id, urls: urls)
        if Task.isCancelled { return }
        if let loaded = result.image {
            image = loaded
        } else {
            failed = true
            onFailure?(result.reasons.joined(separator: "\n"))
        }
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
