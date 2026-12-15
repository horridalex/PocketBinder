import BinderCore
import Foundation

/// iCloud Drive 등 사용자가 고른 파일을 NSFileCoordinator로 안전하게 읽고 씁니다.
/// 모든 함수는 메인 스레드가 아닌 곳에서 호출합니다.
enum FileAccess {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func read(_ url: URL) throws -> String {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var coordinatorError: NSError?
        var result: Result<String, Error> = .failure(Failure(message: "파일을 읽지 못했습니다."))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            result = Result { try decode(Data(contentsOf: readURL)) }
        }
        if let coordinatorError {
            // 조정된 읽기가 안 되면 직접 한 번 더 읽어 봅니다.
            if let data = try? Data(contentsOf: url), let text = try? decode(data) { return text }
            throw Failure(message: "파일을 읽지 못했습니다. 파일 앱에서 이 파일을 한 번 눌러 내려받은 뒤 다시 골라 주세요. (\(coordinatorError.domain) \(coordinatorError.code): \(coordinatorError.localizedDescription))")
        }
        switch result {
        case .success(let text): return text
        case .failure(let error):
            if let data = try? Data(contentsOf: url), let text = try? decode(data) { return text }
            let ns = error as NSError
            throw Failure(message: "파일을 읽지 못했습니다. (\(ns.domain) \(ns.code): \(ns.localizedDescription))")
        }
    }

    static func write(_ text: String, to url: URL) throws {
        var coordinatorError: NSError?
        var result: Result<Void, Error> = .failure(Failure(message: "파일에 저장하지 못했습니다."))
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { writeURL in
            // 보안 범위가 파일 하나에만 있으므로 같은 폴더에 임시 파일을 만드는 원자적 쓰기는 쓰지 않습니다.
            result = Result { try Data(text.utf8).write(to: writeURL) }
        }
        if let coordinatorError { throw coordinatorError }
        try result.get()
    }

    /// UTF-8(BOM 허용)을 우선 시도하고, 엑셀에서 저장한 CP949 CSV도 읽습니다.
    static func decode(_ data: Data) throws -> String {
        if var text = String(data: data, encoding: .utf8) {
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            return text
        }
        let korean = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
        if let text = String(data: data, encoding: String.Encoding(rawValue: korean)) { return text }
        throw Failure(message: "텍스트 파일만 읽을 수 있습니다.")
    }

    /// 파일 선택기로 받은 URL을 읽고, 다음 실행에 다시 열 수 있도록 북마크를 만듭니다.
    static func bookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolve(_ bookmark: Data) throws -> (url: URL, refreshed: Data?) {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale ? try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) : nil)
    }
}

/// 파일 앱 › 나의 iPhone › 포켓 바인더 › Backups 에 날짜별 미션 기록 백업을 남깁니다.
enum Backups {
    static let keep = 14

    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups", isDirectory: true)
    }

    /// 가장 최근 날짜의 백업.
    static func latest() -> MissionProgress? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("Missions-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .lazy
            .compactMap { (try? Data(contentsOf: $0)).flatMap { String(data: $0, encoding: .utf8) }.flatMap { try? MissionProgress.parse($0) } }
            .first
    }

    static func save(_ raw: String, now: Date = Date()) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let file = folder.appendingPathComponent("Missions-\(formatter.string(from: now)).json")
            try Data(raw.utf8).write(to: file, options: .atomic)
            let files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("Missions-") && $0.pathExtension == "json" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in files.dropFirst(keep) { try? manager.removeItem(at: old) }
        } catch {
            // 백업 실패는 저장 자체를 막지 않습니다.
        }
    }
}
