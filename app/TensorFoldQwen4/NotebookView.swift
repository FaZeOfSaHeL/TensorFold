import SwiftUI
import WebKit
import UniformTypeIdentifiers
import VisionKit

@MainActor
private final class NotebookBridge: ObservableObject {
    weak var web: WKWebView?
    var pending: Int?
    var job: Task<Void, Never>?
    @Published var file = false
    @Published var scanner = false
    @Published var voice = false
    func reply(_ id: Int, _ object: Any = [:] as [String: String], error: String = "") {
        if pending == id { pending = nil }
        web?.callAsyncJavaScript("window.tfReceive(ticket, value, issue)", arguments: [
            "ticket": id, "value": object, "issue": error
        ], in: nil, in: .page, completionHandler: nil)
    }
    func end(_ text: String = "", name: String = "", truncated: Bool = false) {
        guard let id = pending else { return }
        reply(id, ["text": text,"name": name,"truncated": truncated] as [String: Any],
              error: text.isEmpty ? "Keine Eingabe übernommen." : "")
    }
    func stop() {
        job?.cancel()
        job = nil
        pending = nil
    }
}

private struct NotebookBrowser: UIViewRepresentable {
    let bridge: NotebookBridge
    let capture: Bool
    var start: String = ""
    var seed: String = ""
    let handle: (Int, String, NotebookRequest) -> Void

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: NotebookBrowser
        init(_ value: NotebookBrowser) { parent = value }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.webView === parent.bridge.web,
                  let object = message.body as? [String: Any], let id = object["id"] as? Int,
                  let action = object["action"] as? String, let args = object["args"] as? [String: Any],
                  let json = try? JSONSerialization.data(withJSONObject: args), json.count <= 4 * 1024 * 1024,
                  let request = try? JSONDecoder().decode(NotebookRequest.self, from: json) else { return }
            parent.handle(id, action, request)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" &&
                            navigationAction.navigationType == .other ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(context.coordinator, name: "notebook")
        let entry = capture ? "capture" : start
        if !entry.isEmpty, let options = try? JSONSerialization.data(withJSONObject: ["start": entry, "seed": String(seed.prefix(120_000))]) {
            config.userContentController.addUserScript(WKUserScript(source: "window.tfStarter=" + String(decoding: options, as: UTF8.self),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.scrollView.keyboardDismissMode = .interactive
        web.allowsLinkPreview = false
        bridge.web = web
        if let page = Bundle.main.url(forResource: "Notebook", withExtension: "html"),
           let contents = try? String(contentsOf: page, encoding: .utf8) { web.loadHTMLString(contents, baseURL: nil) }
        else { web.loadHTMLString("<p>Das Dashboard fehlt in diesem Build.</p>", baseURL: nil) }
        return web
    }
    func updateUIView(_ webView: WKWebView, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.parent.bridge.stop()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "notebook")
        webView.stopLoading()
    }
}

private struct NotebookScanner: UIViewControllerRepresentable {
    let finish: ([UIImage]) -> Void
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: NotebookScanner
        init(_ parent: NotebookScanner) { self.parent = parent }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.finish([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { parent.finish([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.finish((0..<min(10, scan.pageCount)).map {
                ImageRgbConverter.downsample(image: scan.imageOfPage(at: $0), maxSide: 2200)
            })
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
}

private struct NotebookDictation: View {
    @StateObject private var voice = VoiceManager()
    @State private var draft = ""
    let finish: (String) -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section("Transkript") {
                    TextEditor(text: $draft).frame(minHeight: 160)
                    if let problem = voice.voiceError { Text(problem).foregroundStyle(.orange) }
                    Button(voice.isListening ? "Anhalten" : "Diktieren") {
                        if voice.isListening { voice.stopListening(triggerFinal: true) }
                        else {
                            let before = draft.isEmpty ? "" : draft + "\n"
                            voice.sessionLocalOnly = true
                            voice.startListening(onTranscript: { draft = before + $0 }, onFinal: { draft = before + $0 })
                        }
                    }.disabled(voice.isStarting)
                    Text("Lokale Spracherkennung. Du kannst den Text vor der Übernahme bearbeiten.").font(.footnote)
                }
            }
            .navigationTitle("Sprachnotiz")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { finish("") } }
                ToolbarItem(placement: .confirmationAction) { Button("Übernehmen") { finish(draft) }.disabled(draft.isEmpty) }
            }
        }
        .onDisappear { voice.stopListening() }
    }
}
struct NotebookView: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @StateObject private var bridge = NotebookBridge()
    let source: ObsidianKnowledge.Source
    let capture: Bool
    var start: String = ""
    var seed: String = ""
    let leave: () -> Void
    @State private var destination: UUID?
    private var allowed: Bool {
        engine.isUnlocked && !engine.isTemporary && engine.deviceAccess.mode != .off &&
        engine.obsidian.sources.contains(where: { $0.id == source.id })
    }

    var body: some View {
        Group {
            if allowed {
                NotebookBrowser(bridge: bridge, capture: capture, start: start, seed: seed, handle: handle)
            } else {
                ContentUnavailableView("Vault nicht verfügbar", systemImage: "lock", description: Text("Prüfe die Ordnerfreigabe."))
            }
        }
        .navigationTitle("Obsidian")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { destination = engine.activeThreadId }
        .onChange(of: phase) { _, value in
            if value == .background { bridge.job?.cancel() }
        }
        .fileImporter(isPresented: $bridge.file, allowedContentTypes: [.data], allowsMultipleSelection: true) { response in
            guard let urls = try? response.get(), allowed else { bridge.end(); return }
            Task {
                let read = await ReadingBatch.load(Array(urls.prefix(8)))
                guard allowed, let excerpt = read.excerpt(query: "", budget: 120000) else { bridge.end(); return }
                let body = read.passages.map { "## " + $0.filename + " · " + $0.label + "\n\n" + $0.text }.joined(separator: "\n\n")
                bridge.end(String(body.prefix(120000)), name: excerpt.filename, truncated: excerpt.wasTruncated || body.count > 120000)
            }
        }
        .sheet(isPresented: $bridge.voice, onDismiss: { bridge.end() }) {
            NotebookDictation { text in bridge.end(text, name: "Sprachnotiz"); bridge.voice = false }
        }
        .sheet(isPresented: $bridge.scanner) {
            NotebookScanner { images in
                bridge.scanner = false
                Task {
                    var lines = [String]()
                    for (i,image) in images.enumerated() {
                        guard allowed, !Task.isCancelled else { bridge.end(); return }
                        let text = await ImageRgbConverter.recognizeText(in: image)
                        if !text.isEmpty { lines.append("## Seite \(i + 1)\n\n" + text) }
                    }
                    let body = lines.joined(separator: "\n\n")
                    bridge.end(String(body.prefix(120000)), name: "Dokumentscan", truncated: body.count > 120000 || images.count >= 10)
                }
            }.interactiveDismissDisabled()
        }
    }

    private func handle(id: Int, action: String, request: NotebookRequest) {
        guard allowed, let files = try? engine.obsidian.dashboard(source) else {
            bridge.reply(id, error: "Ordner nicht verfügbar. Prüfe die Freigabe.")
            return
        }
        if ["voice","scan","document"].contains(action) {
            guard bridge.pending == nil else { bridge.reply(id, error: "Schließe zuerst die laufende Erfassung."); return }
            bridge.pending = id
            if action == "voice" { bridge.voice = true }
            else if action == "scan" && VNDocumentCameraViewController.isSupported { bridge.scanner = true }
            else { bridge.file = true }
            return
        }
        if action == "clip" {
            guard bridge.job == nil, !engine.isRemoteMode,
                  let link = request.query, let address = FoldSearch.address(link) else {
                bridge.reply(id, error: "Wähle eine öffentliche HTTPS-Seite im lokalen Modus."); return
            }
            let token = engine.obsidian.revision
            bridge.job = Task {
                defer { bridge.job = nil }
                do {
                    let result = try await FoldSearch.lookup(address.absoluteString, mode: .deep)
                    guard let page = result.first, page.pageRead, page.url == address, allowed,
                          token == engine.obsidian.revision, !Task.isCancelled else { throw CancellationError() }
                    bridge.reply(id, ["title": page.title, "text": page.snippet, "published": page.published ?? ""])
                } catch { bridge.reply(id, error: "Kein öffentlicher Seitentext verfügbar. Füge die markierte Passage ein.") }
            }
            return
        }
        if action == "attach" {
            guard engine.activeThreadId == destination, engine.composerDocument == nil, engine.composerImage == nil,
                  engine.composerDraft.isEmpty, !engine.isGenerating, !engine.isRemoteMode,
                  let value = request.text, !value.isEmpty else {
                bridge.reply(id, error: "Nutze einen leeren, lokalen Chatentwurf ohne Anhänge.")
                return
            }
            engine.searchMode = .offline
            engine.composerDocument = AttachedDocument(filename: String((request.name ?? "Wiki").prefix(100)),
                text: String(value.prefix(32000)), pageCount: nil, wasTruncated: value.count > 32000)
            engine.composerDraft = String((request.query ?? "").prefix(1200))
            bridge.reply(id)
            leave()
            return
        }
        if action == "open" {
            guard let path = request.path, let url = ObsidianVault(folder: files.folder).openURL(path) else {
                bridge.reply(id, error: "Die Notiz ist nicht mehr verfügbar."); return
            }
            openURL(url) { ok in bridge.reply(id, error: ok ? "" : "Obsidian konnte nicht geöffnet werden.") }
            return
        }
        let token = engine.obsidian.revision
        guard bridge.job == nil else { bridge.reply(id, error: "Ein Vorgang läuft noch."); return }
        bridge.job = Task {
            defer { bridge.job = nil }
            let job = Task.detached(priority: .userInitiated) { try files.respond(action, request) }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
                guard allowed, token == engine.obsidian.revision else { throw CancellationError() }
                let payload = try JSONSerialization.jsonObject(with: result)
                bridge.reply(id, payload)
                if action == "save", capture, start != "shared", !seed.isEmpty, engine.activeThreadId == destination,
                   engine.composerDraft == seed, (request.text ?? "").contains(seed) {
                    engine.composerDraft = ""
                }
                if action == "save" || action == "patch" { engine.obsidian.scheduleWiki(force: true) }
            } catch {
                bridge.reply(id, error: "Aktion nicht verfügbar. Prüfe die Freigabe, freien Speicher und den Dateistand. Aktualisiere die Übersicht.")
            }
        }
    }
}

struct NotebookQuickCapture: View {
    var page: String = "capture"
    var seed: String = ""
    private var isCapture: Bool { page == "capture" || page == "shared" }
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if let source = engine.obsidian.sources.first, engine.deviceAccess.mode != .off && !engine.isTemporary {
            if engine.obsidian.sources.count == 1 {
                NotebookView(source: source, capture: isCapture, start: page, seed: seed, leave: { dismiss() })
            } else {
                List(engine.obsidian.sources) { item in
                    NavigationLink(item.name) { NotebookView(source: item, capture: isCapture, start: page, seed: seed, leave: { dismiss() }) }
                }.navigationTitle(isCapture ? "Ziel für die Notiz" : "Vault auswählen")
            }
        } else { ObsidianView() }
    }
}
