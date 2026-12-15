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
        memory.countLimit = 400
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration)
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
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data)
            else { return nil }
            try? data.write(to: file, options: .atomic)
            return image.preparingForDisplay() ?? image
        }
        running[url] = task
        let image = await task.value
        running[url] = nil
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    private static func fileName(for url: URL) -> String {
        url.path.split(separator: "/").suffix(4).joined(separator: "_")
    }
}

struct CardImage: View {
    let card: Card
    var large = false
    @State private var image: UIImage?
    @State private var failed = false

    private var url: URL? { large ? card.largeImageURL : card.thumbnailURL }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .overlay {
                        if url == nil || failed {
                            Text(card.id)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    }
            }
        }
        .aspectRatio(367.0 / 512.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: large ? 14 : 6, style: .continuous))
        .task(id: url) {
            guard let url else { return }
            failed = false
            let loaded = await ImageStore.shared.image(for: url)
            if Task.isCancelled { return }
            image = loaded
            failed = loaded == nil
        }
    }
}
