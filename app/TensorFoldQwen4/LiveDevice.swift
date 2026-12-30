import SwiftUI
import EventKit
import EventKitUI
import MessageUI
import AVFoundation
import WebKit

@MainActor
final class LiveBrowser: NSObject, WKNavigationDelegate, ObservableObject {
    @Published var location = ""
    @Published var loading = false
    private var allowed = ""
    private var completed: Result<Void, Error>?
    private var navigation: WKNavigation?
    let web: WKWebView

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload,
              action.request.httpMethod == "GET", let url = action.request.url,
              let validated = FoldSearch.address(url.absoluteString),
              validated.host?.lowercased() == allowed, !allowed.isEmpty else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        location = webView.url?.host ?? ""
        if self.navigation === navigation { completed = .success(()) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation { completed = .failure(error) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation { completed = .failure(error) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        completed = .failure(LiveInstruction.Problem("Webansicht beendet. Öffne die Seite erneut."))
    }
    func stop() {
        allowed = ""
        loading = false
        navigation = nil
        web.stopLoading()
    }
    func visit(_ address: URL) async throws {
        stop()
        completed = nil
        allowed = address.host?.lowercased() ?? ""
        location = allowed
        loading = true
        guard let request = web.load(URLRequest(url: address, timeoutInterval: 22)) else {
            loading = false
            throw LiveInstruction.Problem("Webseite nicht verfügbar.")
        }
        navigation = request
        defer { if navigation === request { loading = false } }
        for _ in 0..<240 {
            try Task.checkCancellation()
            guard navigation === request else { throw CancellationError() }
            if let result = completed { return try result.get() }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        stop()
        throw LiveInstruction.Problem("Webseite antwortet nicht. Prüfe Adresse und Verbindung.")
    }
    func perform(_ action: LiveInstruction) async throws -> String {
        guard !allowed.isEmpty, web.url?.host?.lowercased() == allowed else {
            throw LiveInstruction.Problem("Öffne die Webseite erneut.")
        }
        if action.kind == .finde {
            let config = WKFindConfiguration()
            config.caseSensitive = false
            let hit: Bool = await withCheckedContinuation { done in
                web.find(action.value, configuration: config) { result in
                    done.resume(returning: result.matchFound)
                }
            }
            guard hit else { throw LiveInstruction.Problem("Text auf dieser Seite nicht gefunden.") }
            return "Treffer markiert"
        }
        let scroll = web.scrollView
        let up = action.value.lowercased() == "hoch"
        let jump = max(120, scroll.bounds.height * 0.78)
        let limit = max(0, scroll.contentSize.height - scroll.bounds.height)
        let y = min(limit, max(0, scroll.contentOffset.y + (up ? -jump : jump)))
        let moved = abs(scroll.contentOffset.y - y) > 1
        scroll.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        return moved ? "Ansicht verschoben" : "Seitenrand erreicht"
    }
}

struct LiveWebSurface: UIViewRepresentable {
    let browser: LiveBrowser
    func makeUIView(context: Context) -> WKWebView { browser.web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct LiveSystemSheet: UIViewControllerRepresentable {
    let step: LiveInstruction
    let finish: (String, Bool) -> Void

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate,
                             MFMessageComposeViewControllerDelegate, EKEventEditViewDelegate {
        let finish: (String, Bool) -> Void
        init(_ finish: @escaping (String, Bool) -> Void) { self.finish = finish }
        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            switch result {
            case .sent: finish("Zum Versand übergeben",true)
            case .saved: finish("Entwurf gesichert",true)
            case .cancelled: finish("Mail verworfen",false)
            default: finish("Versand fehlgeschlagen",false)
            }
        }
        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            finish(result == .sent ? "Zum Versand übergeben" : "Nachricht nicht gesendet", result == .sent)
        }
        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            finish(action == .saved ? "Termin gespeichert" : "Termin nicht gespeichert",action == .saved)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIViewController {
        if step.kind == .mail {
            let c = MFMailComposeViewController()
            c.mailComposeDelegate = context.coordinator
            c.setSubject(step.value)
            c.setMessageBody(step.extra, isHTML: false)
            return c
        }
        if step.kind == .nachricht {
            let c = MFMessageComposeViewController()
            c.messageComposeDelegate = context.coordinator
            c.body = step.value
            return c
        }
        if step.kind == .termin {
            let c = EKEventEditViewController()
            let store = EKEventStore()
            c.eventStore = store
            let event = EKEvent(eventStore: store)
            event.title = step.value
            let start = LiveInstruction.date(step.extra) ?? Date().addingTimeInterval(3600)
            event.startDate = start
            event.endDate = start.addingTimeInterval(3600)
            c.event = event
            c.editViewDelegate = context.coordinator
            return c
        }
        let c = UIActivityViewController(activityItems: [step.value], applicationActivities: nil)
        let callback = finish
        c.completionWithItemsHandler = { _, done, _, _ in
            DispatchQueue.main.async { callback(done ? "Geteilt" : "Teilen abgebrochen", done) }
        }
        return c
    }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

@MainActor
final class PhoneLiveRun: ObservableObject {
    typealias Issue = LiveInstruction.Problem
    enum Phase { case draft, planning, ready, running, dialog, handoff, finished, stopped, failed }
    @Published var phase: Phase = .draft
    @Published var input = ""
    @Published var note = ""
    @Published var steps: [LiveInstruction] = []
    @Published var index = 0
    @Published var results: [Int:String] = [:]
    @Published var sheet: LiveInstruction?
    @Published var browser: LiveBrowser?
    @Published var automatic = true
    @Published var learn = false
    @Published var learned = ""
    @Published var repeatSuggestion = ""
    private var recent = [String:Int]()
    private var shortcut: LiveCallback?
    private var checkedValue: String?
    private var reliable = true
    private let speaker = AVSpeechSynthesizer()
    func forget() {
        learn = false
        recent.removeAll()
        learned = ""
        repeatSuggestion = ""
    }
    private var currentJob: Task<Void,Never>?
    private var generation = UUID()
    private var lit: AVCaptureDevice?
    private var delivery: (String, Bool)?
    private var pendingHandoff = false
    var current: LiveInstruction? { steps.indices.contains(index) ? steps[index] : nil }

    static func canUse(_ engine: EngineManager) -> Bool {
        engine.isUnlocked && !engine.isTemporary && !engine.isRemoteMode &&
        engine.deviceAccess.mode != .off && engine.toolsEnabled
    }
    private func check(_ engine: EngineManager, _ step: LiveInstruction? = nil) throws {
        try Task.checkCancellation()
        guard Self.canUse(engine), UIApplication.shared.applicationState == .active else {
            throw Issue("Nur in der entsperrten App mit lokalen Werkzeugen verfügbar.")
        }
        if let key = step?.kind.tool, engine.preferences.disabledTools.contains(key) {
            throw Issue("Dieses Werkzeug ist unter Gerätezugriff deaktiviert.")
        }
    }

    func prepare(_ engine: EngineManager, model: Bool) {
        guard phase == .draft, !engine.isGenerating else { return }
        let request = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, request.utf8.count <= (model ? 3000 : 10000) else {
            note = "Gib einen kürzeren Auftrag ein."
            return
        }
        let id = UUID()
        generation = id
        phase = .planning
        note = model ? "Dein lokales Modell erstellt einen Vorschlag …" : "Prüfe die Schritte …"
        currentJob = Task {
            do {
                try check(engine)
                let raw: String
                if model { raw = try await engine.proposeLiveActions(request) }
                else { raw = request }
                try check(engine)
                guard generation == id else { return }
                let plan = try LiveInstruction.parse(raw, proposalFor: model ? request : nil)
                for action in plan {
                    try check(engine,action)
                    if action.kind == .web, FoldSearch.address(action.value) == nil { throw WebIssue.link }
                    if action.kind == .suche { _ = try FoldSearch.requestURL(action.value) }
                }
                steps = plan
                reliable = true
                checkedValue = nil
                results.removeAll()
                index = 0
                phase = .ready
                note = model ? "KI-Vorschlag. Prüfe alle Angaben, besonders Namen und Uhrzeiten." : "Plan geprüft. Noch keine Aktion ausgeführt."
            } catch {
                guard generation == id else { return }
                phase = .draft
                note = error.localizedDescription
            }
        }
    }

    func edit(_ engine: EngineManager) {
        let start = current?.kind == .prüfe ? max(0,index-1) : index
        let remaining = steps.dropFirst(start).map(\.line).joined(separator:"\n")
        stop(engine)
        if !remaining.isEmpty { input = remaining }
        steps = []
        index = 0
        results = [:]
        phase = .draft
        note = ""
    }

    func stop(_ engine: EngineManager) {
        shortcut = nil
        speaker.stopSpeaking(at:.immediate)
        generation = UUID()
        currentJob?.cancel()
        if phase == .planning && engine.isGenerating { engine.cancelGeneration() }
        browser?.stop()
        browser = nil
        off()
        pendingHandoff = false
        delivery = nil
        sheet = nil
        if phase != .draft && phase != .finished {
            phase = .stopped
            note = "Gestoppt. Bereits ausgeführte Aktionen und gestartete Kurzbefehle bleiben bestehen."
        }
    }

    func background(_ engine: EngineManager) {
        off()
        if phase == .handoff || phase == .dialog { return }
        if phase == .running || phase == .planning { stop(engine) }
    }

    func advance(_ engine: EngineManager) {
        guard phase == .ready || phase == .failed, let action = current else { return }
        let id = UUID()
        generation = id
        phase = .running
        note = action.kind.title + " …"
        currentJob = Task {
            do {
                try check(engine,action)
                if action.kind.external {
                    shortcut = action.kind == .kurzbefehl ? LiveCallback() : nil
                    let url = action.kind == .einstellungen ? URL(string: UIApplication.openSettingsURLString) :
                        (action.kind == .kurzbefehl ? shortcut?.url(for:action) : action.destination)
                    guard let url else { throw Issue("Ziel ungültig.") }
                    phase = .handoff
                    pendingHandoff = true
                    note = "Warte auf iOS …"
                    let opened = await UIApplication.shared.open(url, options: [:])
                    guard generation == id, phase == .handoff else { return }
                    pendingHandoff = false
                    guard opened else { throw Issue("iOS konnte das Ziel nicht öffnen.") }
                    note = shortcut == nil ? "An iOS übergeben. Abschluss in der anderen App unbekannt." : "Warte auf die Rückmeldung von Kurzbefehle …"
                    return
                }
                if [.nachricht,.mail,.termin,.teilen].contains(action.kind) {
                    if action.kind == .nachricht && !MFMessageComposeViewController.canSendText() {
                        throw Issue("Nachrichten ist nicht verfügbar. Verwende stattdessen „Teilen“.")
                    }
                    if action.kind == .mail && !MFMailComposeViewController.canSendMail() {
                        throw Issue("Mail ist nicht eingerichtet. Verwende stattdessen „Teilen“.")
                    }
                    delivery = nil
                    phase = .dialog
                    sheet = action
                    note = "Warte auf deine Auswahl …"
                    return
                }
                let report = try await perform(action, engine: engine)
                guard generation == id else { return }
                complete(report)
                if automatic, let following = current, following.kind.onPage || [.akku,.warte,.prüfe].contains(following.kind), phase == .ready {
                    phase = .running
                    note = "Nächste Seitenaktion …"
                    try await Task.sleep(nanoseconds: 1_300_000_000)
                    try check(engine,current)
                    guard generation == id else { return }
                    phase = .ready
                    advance(engine)
                }
            } catch {
                guard generation == id else { return }
                phase = .failed
                note = error.localizedDescription
            }
        }
    }

    func returned(_ url: URL) {
        guard phase == .handoff, current?.kind == .kurzbefehl, let reply = shortcut?.read(url) else { return }
        shortcut = nil
        pendingHandoff = false
        switch reply {
        case .ok(let text):
            checkedValue = text
            complete(text.isEmpty ? "Kurzbefehl beendet, kein Text zurückgegeben." : "Rückgabe · " + text)
            if let next = current, next.kind == .prüfe, automatic {
                do { complete(try compare(next)) }
                catch { phase = .failed; note = error.localizedDescription }
            }
        case .cancel: phase = .failed; note = "Kurzbefehl abgebrochen. Keine Folgeschritte ausgeführt."
        case .failed(let reason): phase = .failed; note = reason.isEmpty ? "Kurzbefehl fehlgeschlagen." : reason
        }
    }
    private func compare(_ step: LiveInstruction) throws -> String {
        guard let value = checkedValue, value.localizedCaseInsensitiveContains(step.value) else {
            throw Issue("Der erwartete Text fehlt. Prüfe das Ergebnis und bearbeite bei Bedarf den Ablauf.")
        }
        return "Im Ergebnis gefunden · " + step.value
    }
    private func complete(_ result: String) {
        if current?.kind == .akku || current?.kind == .helligkeit { checkedValue = result }
        results[index] = result
        index += 1
        phase = current == nil ? .finished : .ready
        note = current == nil ? "Ablauf beendet." : "Nächster Schritt wartet auf dich."
        if current == nil, reliable, learn, steps.count > 1 {
            let lines = steps.map(\.line).joined(separator:"\n")
            recent[lines,default:0] += 1
            learned = lines
            if recent[lines,default:0] >= 2 { repeatSuggestion = lines }
        }
    }
    var mayResume: Bool { phase == .handoff && !pendingHandoff }
    func resume() {
        guard mayResume else { return }
        shortcut = nil
        reliable = false
        checkedValue = nil
        complete("An iOS übergeben · Ergebnis unbekannt")
    }
    func dialogResult(_ result: String,_ success: Bool) {
        guard phase == .dialog else { return }
        delivery = (result,success)
        sheet = nil
    }
    func dismissed() {
        guard phase == .dialog else { return }
        let (result,success) = delivery ?? ("Abgebrochen",false)
        delivery = nil
        if success { complete(result) }
        else { phase = .failed; note = result }
    }

    private func off() {
        guard let camera = lit else { return }
        if (try? camera.lockForConfiguration()) != nil {
            camera.torchMode = .off
            camera.unlockForConfiguration()
            lit = nil
        }
    }

    private func perform(_ action: LiveInstruction, engine: EngineManager) async throws -> String {
        switch action.kind {
        case .prüfe: return try compare(action)
        case .warte:
            try await Task.sleep(for:.seconds(Int(action.value) ?? 1))
            try check(engine,action)
            return "Pause beendet"
        case .vibrieren:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return "Signal angefordert"
        case .akku:
            let phone = UIDevice.current
            let previous = phone.isBatteryMonitoringEnabled
            phone.isBatteryMonitoringEnabled = true
            defer { phone.isBatteryMonitoringEnabled = previous }
            let level = phone.batteryLevel
            guard level >= 0 else { throw Issue("Akkustand nicht verfügbar.") }
            return "Akku \(Int((level*100).rounded())) % · Stromsparmodus " + (ProcessInfo.processInfo.isLowPowerModeEnabled ? "an" : "aus")
        case .helligkeit:
            guard let amount = Int(action.value), let screen = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })?.screen else {
                throw Issue("Kein aktiver Bildschirm.")
            }
            screen.brightness = CGFloat(amount)/100
            let actual = Int((screen.brightness*100).rounded())
            guard abs(actual-amount) <= 1 else { throw Issue("Helligkeit weicht ab. Aktuell \(actual) %.") }
            return "Helligkeit \(actual) %"
        case .vorlesen:
            let words = AVSpeechUtterance(string:action.value)
            words.voice = AVSpeechSynthesisVoice(language:"de-DE")
            speaker.speak(words)
            return "Sprachausgabe gestartet"
        case .web,.suche:
            let address = action.kind == .web ? FoldSearch.address(action.value) : action.destination
            guard let url = address else { throw WebIssue.link }
            let page = LiveBrowser()
            browser?.stop()
            browser = page
            try await page.visit(url)
            return "Geöffnet · " + (url.host ?? "Web")
        case .finde,.scrolle:
            guard let page = browser else { throw Issue("Keine Seite geöffnet.") }
            return try await page.perform(action)
        case .kopiere:
            UIPasteboard.general.setItems([["public.utf8-plain-text":action.value]],options:[.localOnly:true])
            return "Auf diesem iPhone kopiert"
        case .licht:
            let activate = action.value.lowercased() == "an"
            guard let camera = AVCaptureDevice.default(for: .video), camera.hasTorch,
                  camera.isTorchModeSupported(activate ? .on : .off) else { throw Issue("Taschenlampe nicht verfügbar.") }
            if activate && AVCaptureDevice.authorizationStatus(for: .video) != .authorized {
                guard await AVCaptureDevice.requestAccess(for: .video) else { throw Issue("Kamera nicht freigegeben.") }
            }
            try check(engine,action)
            try camera.lockForConfiguration()
            defer { camera.unlockForConfiguration() }
            if activate { try camera.setTorchModeOn(level: 0.45); lit = camera }
            else { camera.torchMode = .off; lit = nil }
            return activate ? "Licht an bis zum Verlassen" : "Licht aus"
        case .erinnerung:
            let store = EKEventStore()
            guard try await store.requestFullAccessToReminders() else { throw Issue("Keine Freigabe für Erinnerungen.") }
            try check(engine,action)
            guard let calendar = store.defaultCalendarForNewReminders() else { throw Issue("Keine Standardliste verfügbar.") }
            let item = EKReminder(eventStore: store)
            item.calendar = calendar
            item.title = action.value
            if !action.extra.isEmpty {
                guard let date = LiveInstruction.date(action.extra), date > Date() else { throw Issue("Wähle eine Uhrzeit in der Zukunft.") }
                item.dueDateComponents = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute], from: date)
                item.addAlarm(EKAlarm(absoluteDate: date))
            }
            try store.save(item, commit: true)
            return "Erinnerung gespeichert"
        default: throw Issue("Aktion nicht verfügbar.")
        }
    }
}
