import Foundation
import AVFoundation
import Speech
import Combine

@MainActor
final class VoiceManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var liveTranscript = ""
    @Published var autoSpeakEnabled = UserDefaults.standard.bool(forKey: "tf.readAloud") {
        didSet {
            UserDefaults.standard.set(autoSpeakEnabled, forKey: "tf.readAloud")
            if !autoSpeakEnabled { stopSpeaking() }
        }
    }
    @Published var autoSendAfterDictation = UserDefaults.standard.bool(forKey: "tf.sendDictation") {
        didSet { UserDefaults.standard.set(autoSendAfterDictation, forKey: "tf.sendDictation") }
    }
    var sessionLocalOnly = false
    @Published var deviceOnly = !UserDefaults.standard.bool(forKey: "tf.allowSpeechService") {
        didSet {
            UserDefaults.standard.set(!deviceOnly, forKey: "tf.allowSpeechService")
            stopListening()
        }
    }
    @Published var voiceLocale = UserDefaults.standard.string(forKey: "tf.voiceLocale") ?? "de-DE" {
        didSet {
            UserDefaults.standard.set(voiceLocale, forKey: "tf.voiceLocale")
            stopListening()
            speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: voiceLocale))
        }
    }
    @Published var rateMultiplier: Double = (UserDefaults.standard.object(forKey: "tf.speechRate") as? Double) ?? 1 {
        didSet { UserDefaults.standard.set(rateMultiplier, forKey: "tf.speechRate") }
    }
    @Published private(set) var isStarting = false
    var canDictateOffline: Bool { speechRecognizer?.supportsOnDeviceRecognition == true }
    private var requestID = UUID()
    private var tapInstalled = false
    private var silenced = false
    @Published var isSpeaking = false
    @Published var voiceError: String?

    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?

    private var streamBuffer = ""
    private var inToolCallMarkup = false
    private var onFinalCallback: ((String) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: voiceLocale))
    }

    // MARK: - Speech-to-Text (Microphone Input)

    func toggleListening(onTranscript: @escaping (String) -> Void, onFinal: @escaping (String) -> Void) {
        if isListening || isStarting {
            stopListening(triggerFinal: true)
        } else {
            startListening(onTranscript: onTranscript, onFinal: onFinal)
        }
    }

    func startListening(onTranscript: @escaping (String) -> Void, onFinal: @escaping (String) -> Void) {
        stopListening()
        stopSpeaking()
        voiceError = nil
        guard !(deviceOnly || sessionLocalOnly) || canDictateOffline else {
            voiceError = "Für diese Sprache ist kein lokales Diktat verfügbar. Prüfe die Spracheinstellungen."
            return
        }
        let token = UUID()
        requestID = token
        isStarting = true
        liveTranscript = ""

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            Task { @MainActor [weak self] in
                guard let self, self.requestID == token else { return }
                guard authStatus == .authorized else {
                    self.isStarting = false
                    self.voiceError = "Erlaube die Spracherkennung in den iOS-Einstellungen."
                    return
                }
                let granted = await AVAudioApplication.requestRecordPermission()
                guard self.requestID == token else { return }
                self.isStarting = false
                guard granted else {
                    self.voiceError = "Erlaube den Mikrofonzugriff in den iOS-Einstellungen."
                    return
                }
                self.onFinalCallback = onFinal
                self.beginAudioCapture(onTranscript: onTranscript)
            }
        }
    }

    private func beginAudioCapture(onTranscript: @escaping (String) -> Void) {
        let token = requestID
        guard let recognizer = speechRecognizer, recognizer.isAvailable,
              !(deviceOnly || sessionLocalOnly) || recognizer.supportsOnDeviceRecognition else {
            voiceError = "Die Spracherkennung ist gerade nicht verfügbar."
            stopListening()
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                req.requiresOnDeviceRecognition = true
            }
            recognitionRequest = req
            liveTranscript = ""

            let inputNode = audioEngine.inputNode
            let fmt = inputNode.outputFormat(forBus: 0)
            guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
                voiceError = "Es ist kein aktives Mikrofon verfügbar."
                stopListening()
                return
            }
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak req] buffer, _ in
                req?.append(buffer)
            }
            tapInstalled = true

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true

            recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self, self.requestID == token, self.isListening else { return }
                    if let res = result {
                        let text = res.bestTranscription.formattedString
                        self.liveTranscript = text
                        onTranscript(text)
                        if res.isFinal {
                            self.stopListening(triggerFinal: true)
                        }
                    } else if let err = error {
                        if self.isListening {
                            self.voiceError = err.localizedDescription
                            self.stopListening(triggerFinal: false)
                        }
                    }
                }
            }
        } catch {
            voiceError = "Aufnahme fehlgeschlagen: \(error.localizedDescription)"
            stopListening(triggerFinal: false)
        }
    }

    func stopListening(triggerFinal: Bool = false) {
        requestID = UUID()
        isStarting = false
        let captured = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if recognitionRequest != nil && !isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false

        let cb = onFinalCallback
        onFinalCallback = nil
        if triggerFinal, !captured.isEmpty {
            cb?(captured)
        }
    }

    // MARK: - Streaming & On-Demand Voice Synthesis (TTS Output)

    func beginAssistantStream() {
        streamBuffer = ""
        inToolCallMarkup = false
        silenced = isStarting || isListening
    }

    func feedStreamedText(_ chunk: String) {
        guard autoSpeakEnabled, !silenced, !chunk.isEmpty else { return }
        streamBuffer += chunk

        // Suppress raw <tool_call>...</tool_call> blocks from being read aloud.
        while true {
            if inToolCallMarkup {
                if let endRange = streamBuffer.range(of: "</tool_call>") {
                    streamBuffer.removeSubrange(streamBuffer.startIndex..<endRange.upperBound)
                    inToolCallMarkup = false
                } else {
                    // A closing marker may be split across streamed chunks.
                    streamBuffer = String(streamBuffer.suffix("</tool_call>".count - 1))
                    return
                }
            }
            if let startRange = streamBuffer.range(of: "<tool_call>") {
                let before = String(streamBuffer[..<startRange.lowerBound])
                if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    enqueueSpeech(cleanForSpeech(before))
                }
                streamBuffer.removeSubrange(streamBuffer.startIndex..<startRange.upperBound)
                inToolCallMarkup = true
            } else {
                break
            }
        }

        // Flush completed sentences as soon as punctuation or paragraph break arrives.
        let terminators: [String] = [". ", "! ", "? ", "\n\n", ":\n"]
        while let splitIdx = earliestBoundary(in: streamBuffer, markers: terminators) {
            let sentence = String(streamBuffer[..<splitIdx])
            streamBuffer.removeSubrange(streamBuffer.startIndex..<splitIdx)
            let cleaned = cleanForSpeech(sentence)
            if !cleaned.isEmpty {
                enqueueSpeech(cleaned)
            }
        }
    }

    func flushStreamedSpeech() {
        guard autoSpeakEnabled, !silenced, !inToolCallMarkup else {
            streamBuffer = ""
            return
        }
        let tail = cleanForSpeech(streamBuffer)
        streamBuffer = ""
        if !tail.isEmpty {
            enqueueSpeech(tail)
        }
    }

    func speakFullMessage(_ text: String) {
        stopListening()
        stopSpeaking()
        let cleaned = cleanForSpeech(text)
        guard !cleaned.isEmpty else { return }
        enqueueSpeech(cleaned)
    }

    func stopSpeaking() {
        silenced = true
        streamBuffer = ""
        inToolCallMarkup = false
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
        releaseSessionIfIdle()
    }

    private func releaseSessionIfIdle() {
        guard !isListening, !isStarting, !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func configurePlaybackSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            // Non-fatal; synthesizer can still play via default route.
        }
    }

    private func preferredVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == voiceLocale }
        if let premium = voices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = voices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return AVSpeechSynthesisVoice(language: voiceLocale)
    }

    private func enqueueSpeech(_ text: String) {
        guard !text.isEmpty, !isListening, !isStarting else { return }
        if !isSpeaking { configurePlaybackSession() }
        let utt = AVSpeechUtterance(string: text)
        utt.voice = preferredVoice()
        utt.rate = AVSpeechUtteranceDefaultSpeechRate * Float(min(1.5, max(0.65, rateMultiplier)))
        utt.preUtteranceDelay = 0.02
        synthesizer.speak(utt)
        isSpeaking = true
    }

    private func earliestBoundary(in text: String, markers: [String]) -> String.Index? {
        var best: String.Index?
        for m in markers {
            if let r = text.range(of: m) {
                if best == nil || r.upperBound < best! {
                    best = r.upperBound
                }
            }
        }
        return best
    }

    private func cleanForSpeech(_ raw: String) -> String {
        var s = raw
        // Strip <tool_call>...</tool_call> if present.
        while let r1 = s.range(of: "<tool_call>"), let r2 = s.range(of: "</tool_call>", range: r1.lowerBound..<s.endIndex) {
            s.removeSubrange(r1.lowerBound..<r2.upperBound)
        }
        // Strip markdown formatting noise for natural speech.
        s = s.replacingOccurrences(of: "```", with: " ")
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        s = s.replacingOccurrences(of: "### ", with: "")
        s = s.replacingOccurrences(of: "## ", with: "")
        s = s.replacingOccurrences(of: "# ", with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            if !self.synthesizer.isSpeaking {
                self.isSpeaking = false
                self.releaseSessionIfIdle()
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.synthesizer.isSpeaking else { return }
            self.isSpeaking = false
            self.releaseSessionIfIdle()
        }
    }
}
