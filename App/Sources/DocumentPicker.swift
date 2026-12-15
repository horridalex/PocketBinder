import UIKit
import UniformTypeIdentifiers

/// iOS 문서 선택 창을 직접 띄웁니다.
///
/// SwiftUI의 `fileImporter`/`fileExporter`를 한 화면에 함께 두면 파일을 골라도 결과가 전달되지 않는
/// 경우가 있어, UIKit 선택 창을 맨 위 화면에서 띄우고 결과를 받습니다.
@MainActor
enum DocumentPicker {
    /// 기존 파일을 엽니다. 회색으로 막히지 않도록 모든 파일을 보여 주고, 내용은 열 때 확인합니다.
    static func open(_ completion: @escaping (URL?) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .data], asCopy: false)
        picker.allowsMultipleSelection = false
        present(picker, completion: completion)
    }

    /// 글을 새 파일로 저장합니다. 사용자가 고른 위치의 파일 주소를 돌려줍니다.
    static func export(_ text: String, filename: String, _ completion: @escaping (URL?) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file, options: .atomic)
        } catch {
            completion(nil)
            return
        }
        // asCopy: false는 임시 파일을 고른 위치로 옮기고, 옮긴 파일의 주소를 돌려줍니다.
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: false)
        present(picker) { url in
            try? FileManager.default.removeItem(at: folder)
            completion(url)
        }
    }

    private static var active: Delegate?

    private static func present(_ picker: UIDocumentPickerViewController, completion: @escaping (URL?) -> Void) {
        guard let top = topViewController() else {
            completion(nil)
            return
        }
        let delegate = Delegate { url in
            active = nil
            completion(url)
        }
        active = delegate
        picker.delegate = delegate
        picker.modalPresentationStyle = .formSheet
        top.present(picker, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let finish: (URL?) -> Void
        private var done = false

        init(finish: @escaping (URL?) -> Void) {
            self.finish = finish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            complete(nil)
        }

        private func complete(_ url: URL?) {
            guard !done else { return }
            done = true
            // 선택 창이 완전히 닫힌 뒤에 결과를 넘겨야 다음 안내 창이 뜰 수 있습니다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.finish(url) }
        }
    }
}
