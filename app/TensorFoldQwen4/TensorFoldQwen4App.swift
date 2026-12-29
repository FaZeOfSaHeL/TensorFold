import SwiftUI
import LocalAuthentication
import AppIntents
import UserNotifications

struct OpenTensorFoldChat: AppIntent {
    static var title: LocalizedStringResource = "Chat öffnen"
    static var openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "tf.openChat")
        return .result()
    }
}

struct OpenTensorFoldNote: AppIntent {
    static var title: LocalizedStringResource = "Obsidian-Notiz erfassen"
    static var openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "tf.openChat")
        UserDefaults.standard.set(true, forKey: "tf.openWiki")
        return .result()
    }
}

struct TensorFoldShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenTensorFoldNote(), phrases: ["Notiz in \(.applicationName) erfassen"], shortTitle: "Notiz erfassen", systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenTensorFoldChat(), phrases: ["Chat in \(.applicationName) öffnen"], shortTitle: "Chat öffnen", systemImageName: "bubble.left")
    }
}

@main
struct TensorFoldQwen4App: App {
    init() {
        UNUserNotificationCenter.current().delegate = ReminderDelegate.shared
    }

    @StateObject private var engine = EngineManager()
    @StateObject private var voice = VoiceManager()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("tf.theme") private var theme = "System"
    @AppStorage("tf.lock") private var protected = false
    @AppStorage("tf.openChat") private var openChat = false
    @AppStorage("tf.openTimers") private var openTimers = false
    @State private var checking = false

    var body: some Scene {
        WindowGroup {
            Group {
                if engine.isUnlocked {
                    ContentView()
                        .environmentObject(engine)
                        .environmentObject(voice)
                        .alert("Werkzeug erlauben?", isPresented: Binding(get: { engine.toolConfirmation != nil }, set: { _ in })) {
                            Button("Einmal erlauben") { engine.answerPermission(true) }
                            Button("Ablehnen", role: .cancel) { engine.answerPermission(false) }
                        } message: { Text(engine.toolConfirmation ?? "") }
                } else {
                    VStack(spacing: 18) {
                        Image("FoldMark").resizable().frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 20))
                        Button("TensorFold entsperren") { unlock() }.buttonStyle(.borderedProminent).disabled(checking)
                    }
                }
            }
            .preferredColorScheme(theme == "System" ? nil : (theme == "Hell" ? .light : .dark))
            .modifier(FoldLiveStatus(engine: engine))
            .onChange(of: engine.isUnlocked) { _, open in
                if open { engine.cloudSync.schedule(engine: engine) }
            }
            .onAppear { if !protected || scenePhase == .active { unlock() } }
            .onChange(of: openTimers) { _, requested in
                if requested && engine.isUnlocked && !engine.isTemporary { engine.selectedTab = 2 }
            }
            .onChange(of: openChat) { _, _ in applyShortcut() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background && protected {
                    voice.stopListening()
                    voice.stopSpeaking()
                    engine.isUnlocked = false
                }
                engine.handleScenePhaseChange(phase)
                if phase == .active {
                    if !engine.isUnlocked { unlock() }
                    applyShortcut()
                }
            }
        }
    }

    private func applyShortcut() {
        if openChat && engine.isUnlocked { engine.selectedTab = 2; openChat = false }
    }

    private func unlock() {
        guard !checking else { return }
        if !protected {
            engine.isUnlocked = true
            applyShortcut()
            engine.scheduleNextPrompt()
            return
        }
        checking = true
        Task { @MainActor in
            defer { checking = false }
            let success = try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "TensorFold entsperren")
            if success == true && scenePhase != .background {
                engine.isUnlocked = true
                applyShortcut()
                engine.scheduleNextPrompt()
            }
        }
    }
}
