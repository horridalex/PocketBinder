import SwiftUI
import UniformTypeIdentifiers

/// 내보내기용 JSON 파일.
struct TextFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        text = try FileAccess.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// 진행 중인 내보내기.
struct ExportJob {
    enum Kind {
        /// iCloud에 새 파일로 저장하고 곧바로 연결합니다.
        case linkCopy
        /// 연결하지 않고 사본만 남깁니다.
        case copy
    }

    let kind: Kind
    let file: TextFile

    var contentType: UTType { .json }
    var filename: String { "PocketBinderMissions.json" }
}
