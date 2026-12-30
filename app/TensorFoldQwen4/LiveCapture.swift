import SwiftUI
import CoreImage
import ReplayKit
import UIKit
#if canImport(ScreenCaptureKit)
import ScreenCaptureKit
#endif

struct BroadcastButton: UIViewRepresentable {
    let bundle: String
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame:CGRect(x:0,y:0,width:48,height:48))
        picker.preferredExtension = bundle
        picker.showsMicrophoneButton = false
        return picker
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}

@MainActor
final class LiveCapture: ObservableObject {
    @Published var note = ""
    @Published private(set) var current: ScreenSample?
    @Published private(set) var tracking = false
    @Published private(set) var armed = false
    @Published private(set) var count = 0
    @Published private(set) var hints: [String] = []
    @Published var announce = false
    @Published var readChanges = false
    @Published var watch = "" { didSet { matched = false } }
    @Published private(set) var matched = false
    weak var feedback: VoiceManager?
    private var lastSpeech = Date.distantPast
    private var expiry: Task<Void,Never>?
    private var grant: ScreenBridge.Grant?
    private var driver: AnyObject?
    private var revision = UUID()
    private lazy var bridge = ScreenBridge()
    var active: Bool { tracking || armed }
    var native: Bool {
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { return SCContentSharingPicker.shared.isAvailable }
        #endif
        return false
    }
    var broadcastID: String? {
        guard bridge != nil, let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("FoldBroadcast.appex"),
              let info = NSDictionary(contentsOf:url.appendingPathComponent("Info.plist")),
              let name = info["CFBundleIdentifier"] as? String else { return nil }
        return name
    }

    func arm() {
        guard !active else { return }
        reset()
        let id = revision
        let end = Date().addingTimeInterval(300)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(300)) } catch { return }
            if self?.revision == id { self?.stop(); self?.note = "Die fünf Minuten sind um. Freigabe beendet." }
        }
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *), native {
            armed = true
            note = "Wähle im iOS-Dialog den ganzen Bildschirm."
            let stream = DisplayStream()
            driver = stream
            stream.begin { [weak self] event in
                guard let self, self.revision == id else { return }
                switch event {
                case .started:
                    self.armed = false
                    self.tracking = true
                    self.note = "Freigabe läuft. Wechsle zur gewünschten App und kehre für die Analyse zurück."
                case .sample(let value): self.accept(value)
                case .ended(let reason):
                    self.stop()
                    self.note = reason
                }
            }
            return
        }
        #endif
        guard broadcastID != nil, let bridge else { stop(); note = "Keine gemeinsame App-Gruppe. Nutze ein Bildschirmfoto."; return }
        bridge.revoke()
        let window = ScreenBridge.Grant(session:id,end:end,away:false)
        do {
            try bridge.update(window)
            grant = window
            armed = true
            note = "Tippe unten auf das Aufnahmesymbol, wähle TensorFold Live und wechsle zur Ziel-App. Kehre vor dem Beenden hierher zurück."
        } catch { stop(); note = error.localizedDescription }
    }

    func phase(_ phase: ScenePhase) {
        if phase == .inactive { return }
        let away = phase == .background
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { (driver as? DisplayStream)?.setAway(away) }
        #endif
        guard var grant, let bridge else { return }
        guard bridge.grant?.session == grant.session else {
            stop()
            note = "Übertragung beendet oder App-Gruppe nicht verfügbar."
            return
        }
        grant.away = away
        do { try bridge.update(grant) } catch { stop(); note = error.localizedDescription; return }
        self.grant = grant
        if !away, let sample = bridge.take() {
            accept(sample)
            armed = false
            tracking = true
            note = "Letzte Aufnahme übernommen. Für weitere Bilder wechsle wieder zur anderen App."
        }
    }

    func accept(_ sample: ScreenSample) {
        let changed = sample.text != current?.text
        for item in sample.flags where !hints.contains(item) { hints.append(item) }
        if changed || sample.text.isEmpty { count += 1 }
        current = sample
        note = sample.text.isEmpty ? "Bild verfügbar, kein Text erkannt." : "Bildschirmtext lokal erkannt."
        guard tracking, driver != nil, changed else { return }
        let key = watch.trimmingCharacters(in:.whitespacesAndNewlines)
        if !key.isEmpty, !matched, sample.text.localizedCaseInsensitiveContains(key) {
            matched = true
            if announce { feedback?.speakFullMessage("Gesuchter Text erkannt."); return }
        }
        guard readChanges, Date().timeIntervalSince(lastSpeech) >= 5, feedback?.isSpeaking == false else { return }
        let words = sample.text.lowercased()
        var cue: String?
        if ["fehlgeschlagen", "fehler", "nicht möglich", "error", "gescheitert"].contains(where:words.contains) {
            cue = "Mögliche Fehlermeldung. Wechsle für eine Erklärung zu TensorFold."
        } else if ["erlauben", "zugriff anfordern", "bestätigen", "zulassen"].contains(where:words.contains) {
            cue = "Eine Bestätigung könnte nötig sein. Prüfe den Dialog."
        } else if ["erfolgreich", "abgeschlossen", "gespeichert"].contains(where:words.contains) {
            cue = "Hinweis auf einen abgeschlossenen Schritt erkannt."
        }
        if let cue { lastSpeech = Date(); feedback?.speakFullMessage(cue) }
    }

    func stop() {
        revision = UUID()
        expiry?.cancel()
        expiry = nil
        #if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { (driver as? DisplayStream)?.end() }
        #endif
        driver = nil
        if let grant { bridge?.revoke(for:grant.session) }
        let wasBroadcast = grant != nil
        grant = nil
        armed = false
        tracking = false
        note = wasBroadcast ? "Analyse gestoppt. Beende eine laufende Übertragung auch am roten iOS-Symbol." : "Freigabe beendet."
    }

    func reset() {
        stop()
        current = nil
        count = 0
        matched = false
        hints = []
        note = ""
    }
}

#if canImport(ScreenCaptureKit)
@available(iOS 27.0, *)
private final class DisplayStream: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput, @unchecked Sendable {
    enum Event { case started, sample(ScreenSample), ended(String) }
    private let frames = DispatchQueue(label:"TensorFold.screen",qos:.utility)
    private let ci = CIContext(options:[.cacheIntermediates:false])
    private var last: TimeInterval = 0
    private var away = false
    @MainActor private var stream: SCStream?
    @MainActor private var receive: ((Event)->Void)?

    @MainActor func begin(_ callback: @escaping (Event)->Void) {
        receive = callback
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func setAway(_ value: Bool) { frames.async { self.away = value } }

    @MainActor func end() {
        receive = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        setAway(false)
        if let previous = stream { Task { try? await previous.stopCapture() } }
        stream = nil
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in receive?(.ended("Freigabe abgebrochen.")) }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in receive?(.ended(error.localizedDescription)) }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if stream === self.stream { receive?(.ended(error.localizedDescription)) }
        }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for existing: SCStream?) {
        Task { @MainActor in
            guard receive != nil else { return }
            do {
                if let previous = self.stream {
                    try await previous.updateContentFilter(filter)
                    return
                }
                let config = SCStreamConfiguration()
                config.minimumFrameInterval = CMTime(value:1,timescale:1)
                let capture = SCStream(filter:filter,configuration:config,delegate:self)
                try capture.addStreamOutput(self,type:.screen,sampleHandlerQueue:frames)
                self.stream = capture
                try await capture.startCapture()
                guard self.stream === capture, receive != nil else { try? await capture.stopCapture(); return }
                receive?(.started)
            } catch { receive?(.ended(error.localizedDescription)) }
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        let now = ProcessInfo.processInfo.systemUptime
        guard away, type == .screen, now-last >= 1.4, let pixel = CMSampleBufferGetImageBuffer(sample) else { return }
        last = now
        autoreleasepool {
            guard let item = try? ScreenSample.analyze(CIImage(cvPixelBuffer:pixel),with:ci) else { return }
            Task { @MainActor in
                guard stream === self.stream else { return }
                receive?(.sample(item))
            }
        }
    }
}
#endif
