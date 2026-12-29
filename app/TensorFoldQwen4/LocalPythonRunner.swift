import SwiftUI
import WebKit

/// Isolated, one-shot interpreter. Only the main document can submit text to the UI.
@MainActor
final class LocalPythonRunner: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    @Published private(set) var executing = false
    @Published private(set) var busy = false
    @Published private(set) var output = ""
    @Published private(set) var problem = ""
    @Published private(set) var browser: WKWebView?
    private var timeout: Task<Void, Never>?
    private var pending: String?
    private let resource = Bundle.main.url(forResource: "PythonBox", withExtension: "html")

    func run(_ code: String) {
        guard !busy else { return }
        output = ""
        problem = ""
        guard let resource else { problem = "Python fehlt in diesem Build."; return }
        guard !code.isEmpty, code.utf8.count <= 900_000 else { problem = "Der Code oder die Datei ist zu groß."; return }
        busy = true
        pending = code
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsAirPlayForMediaPlayback = false
        config.dataDetectorTypes = []
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 8, height: 8), configuration: config)
        browser = web
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false
        web.allowsLinkPreview = false
        web.configuration.userContentController.add(self, name: "pythonResult")
        let rules = #"""
        [
          {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^about:srcdoc$"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^file:.*/PythonBox\\.html$"},"action":{"type":"ignore-previous-rules"}}
        ]
        """#
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "TensorFold.OfflinePython.v1", encodedContentRuleList: rules
        ) { [weak self, weak web] list, _ in
            guard let self, let web, self.browser === web else { return }
            guard let list else { self.finish("Die Schutzregeln für Python konnten nicht geladen werden."); return }
            web.configuration.userContentController.add(list)
            web.loadFileURL(resource, allowingReadAccessTo: resource)
        }
        limit(web, executing: false)
    }

    private func limit(_ web: WKWebView, executing isRunning: Bool) {
        timeout?.cancel()
        executing = isRunning
        timeout = Task { @MainActor [weak self, weak web] in
            try? await Task.sleep(for: .seconds(isRunning ? 25 : 90))
            guard !Task.isCancelled, let web, let self, self.browser === web else { return }
            self.finish(isRunning ? "Zeitlimit von 25 Sekunden erreicht. Kürze das Programm und versuche es erneut." : "Der Python-Start hat länger als 90 Sekunden gedauert. Versuche es erneut.")
        }
    }

    private func finish(_ message: String, result: String = "") {
        timeout?.cancel()
        timeout = nil
        pending = nil
        if let page = browser {
            page.configuration.userContentController.removeScriptMessageHandler(forName: "pythonResult")
            page.navigationDelegate = nil
            page.stopLoading()
            page.loadHTMLString("", baseURL: nil)
        }
        browser = nil
        output = String(result.prefix(40000))
        problem = String(message.prefix(4000))
        busy = false
        executing = false
    }

    func stop() { if busy { finish("Abgebrochen.") } }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard webView === browser, action.navigationType == .other,
              let frame = action.targetFrame, let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        let allowed = frame.isMainFrame ? (url == resource) :
            (url.absoluteString == "about:blank" || url.absoluteString == "about:srcdoc")
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browser, let code = pending else { return }
        pending = nil
        webView.callAsyncJavaScript("window.runPythonBox(code);", arguments: ["code": code],
                                    in: nil, in: .page) { [weak webView, weak self] response in
            guard let self, let webView, self.browser === webView else { return }
            if case .failure = response { self.finish("Python konnte in WebKit nicht starten.") }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let page = browser, message.webView === page, message.frameInfo.isMainFrame,
              message.name == "pythonResult", let value = message.body as? [String: Any] else { return }
        if value["started"] as? Bool == true {
            if !executing { limit(page, executing: true) }
            return
        }
        guard let text = value["output"] as? String, let error = value["error"] as? String else { return }
        finish(error, result: text)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === browser { finish("Die lokale Python-Umgebung konnte nicht geladen werden.") }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === browser { finish("Die Python-Datei konnte nicht geöffnet werden.") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === browser { finish("iOS hat die Python-Umgebung beendet. Probiere einen kleineren Datensatz.") }
    }
}

struct PythonWebHost: UIViewRepresentable {
    let page: WKWebView
    func makeUIView(context: Context) -> WKWebView { page }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
