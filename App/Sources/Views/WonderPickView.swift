import SwiftUI
import WebKit

/// The same deterministic calculator as the standalone tool, bundled for offline use.
struct WonderPickView: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if let url = Bundle.main.url(forResource: "wonderpick", withExtension: "html") {
                    WonderPickWebView(url: url, active: scenePhase == .active)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                        Text("원더픽 계산기를 불러오지 못했습니다.")
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color.pokeBackground)
            .navigationTitle("원더픽")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct WonderPickWebView: UIViewRepresentable {
    let url: URL
    let active: Bool

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: Coordinator.handler)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.keyboardDismissMode = .interactively
        webView.allowsBackForwardNavigationGestures = false
        context.coordinator.load(webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if active { webView.evaluateJavaScript("window.wonderPickRefresh?.()") }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.handler)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let handler = "wonderPickSave"
        private let storageKey = "wonderPick.snapshot.v4"
        private let url: URL

        init(url: URL) { self.url = url }

        func load(_ webView: WKWebView) {
            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            // Base64 avoids interpolating user-entered pack names as executable JavaScript.
            if let data = UserDefaults.standard.data(forKey: storageKey) {
                let encoded = data.base64EncodedString()
                let script = """
                try {
                    window.wonderPickInitial = JSON.parse(new TextDecoder().decode(
                        Uint8Array.from(atob('\(encoded)'), c => c.charCodeAt(0))));
                } catch (_) {}
                """
                controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == Self.handler, message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.standardizedFileURL == url.standardizedFileURL,
                  let value = message.body as? String, let data = value.data(using: .utf8),
                  data.count <= 2_000_000,
                  let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  state["v"] as? Int == 4,
                  let packs = state["packs"] as? [[String: Any]], (1...5).contains(packs.count),
                  state["log"] is [[String: Any]] else { return }
            // Stored separately from mission marks; existing backups and sync stay unchanged.
            UserDefaults.standard.set(data, forKey: storageKey)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let allowed = navigationAction.request.url?.standardizedFileURL == url.standardizedFileURL
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            load(webView)
        }
    }
}
