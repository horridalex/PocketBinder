import SwiftUI
import UniformTypeIdentifiers

/// 내보내기용 텍스트 파일 (JSON 사본, CSV).
struct TextFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText, .plainText] }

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
        case csv
    }

    let kind: Kind
    let file: TextFile

    var contentType: UTType { kind == .csv ? .commaSeparatedText : .json }
    var filename: String { kind == .csv ? "PocketBinder.csv" : "PocketBinder.json" }
}
