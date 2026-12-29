import ActivityKit
import SwiftUI
import UIKit

private enum FoldWidgetAvailability {
    static var installed: Bool {
        guard let location = Bundle.main.builtInPlugInsURL else { return false }
        let executable = location.appendingPathComponent("TensorFoldWidgets.appex/TensorFoldWidgets")
        return FileManager.default.fileExists(atPath: executable.path)
    }
}

/// Keep navigation behind TensorFold's own lock. Never start, cancel or send anything from a URL.
@MainActor
struct FoldLiveStatus: ViewModifier {
    @ObservedObject var engine: EngineManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: FoldDestination?
    @AppStorage("tf.liveActivity") private var enabled = false
    @StateObject private var presenter = FoldActivityPresenter()

    private var runningID: UUID? {
        guard enabled, engine.isUnlocked, !engine.isTemporary, engine.isGenerating else { return nil }
        return engine.messages.last?.id ?? engine.activeThreadId
    }

    private var phase: FoldActivity.Phase {
        if engine.toolConfirmation != nil { return .approval }
        if let message = engine.messages.last, message.role == "assistant", !message.content.isEmpty {
            return .composing
        }
        return .preparing
    }

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard let route = FoldDestination(url: url) else { return }
                destination = route
                navigateIfReady()
            }
            .onChange(of: engine.isUnlocked) { _, _ in navigateIfReady() }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active { navigateIfReady() }
            }
            .task(id: runningID) {
                guard !Task.isCancelled else { return }
                let session = runningID
                presenter.prepare(for: session)
                guard let session else { return }
                // Do not flash the Island for very short replies. A new task supersedes this one.
                do {
                    try await Task.sleep(for: .seconds(1))
                    while !Task.isCancelled && runningID == session {
                        await presenter.refresh(for: session, phase: phase)
                        try await Task.sleep(for: .seconds(4))
                    }
                } catch { /* The generation or view ended. */ }
            }
    }

    private func navigateIfReady() {
        guard scenePhase == .active, engine.isUnlocked, let destination else { return }
        switch destination {
        case .capture:
            engine.selectedTab = 2
            UserDefaults.standard.set(true, forKey: "tf.openWiki")
        case .chat: engine.selectedTab = 2
        case .models: engine.selectedTab = 1
        case .settings: engine.selectedTab = 0
        }
        self.destination = nil
    }
}

@MainActor
private final class FoldActivityPresenter: ObservableObject {
    private var session: UUID?
    private var current: Activity<FoldActivity>?
    private var attempted = false
    private var lastPhase: FoldActivity.Phase?
    private var lastUpdate = Date.distantPast
    private var firstLaunch = true

    func prepare(for next: UUID?) {
        if firstLaunch {
            firstLaunch = false
            // A force-quit can leave an orphaned system activity.
            for old in Activity<FoldActivity>.activities { end(old) }
        }
        guard next != session else { return }
        if let old = current { end(old) }
        session = next
        current = nil
        attempted = false
        lastPhase = nil
        lastUpdate = .distantPast
    }

    private func end(_ activity: Activity<FoldActivity>) {
        let final = ActivityContent(state: FoldActivity.ContentState(phase: .ended), staleDate: nil)
        Task { await activity.end(final, dismissalPolicy: .immediate) }
    }

    func refresh(for id: UUID, phase: FoldActivity.Phase) async {
        guard session == id, !Task.isCancelled else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            if let activity = current { end(activity); current = nil }
            return
        }
        let now = Date()
        // A stale display is explicit when the app is suspended. No background entitlement is required.
        let content = ActivityContent(state: FoldActivity.ContentState(phase: phase),
                                      staleDate: now.addingTimeInterval(90))
        if let current {
            guard current.activityState == .active || current.activityState == .stale else { return }
            guard lastPhase != phase || now.timeIntervalSince(lastUpdate) >= 45 else { return }
            lastPhase = phase
            lastUpdate = now
            await current.update(content)
        } else {
            guard !attempted, UIApplication.shared.applicationState == .active,
                  FoldWidgetAvailability.installed else { return }
            attempted = true
            do {
                current = try Activity<FoldActivity>.request(
                    attributes: FoldActivity(started: now), content: content, pushType: nil
                )
                UserDefaults.standard.removeObject(forKey: "tf.lastLiveWarning")
                lastPhase = phase
                lastUpdate = now
            } catch {
                UserDefaults.standard.set("iOS konnte die Anzeige nicht starten. Prüfe die Live-Aktivitäten in iOS und die Signatur der Erweiterung.", forKey: "tf.lastLiveWarning")
            }
        }
    }
}

struct WidgetPreferencesView: View {
    @AppStorage("tf.liveActivity") private var enabled = false
    @AppStorage("tf.lastLiveWarning") private var warning = ""
    @AppStorage("tf.lock") private var locked = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var authorized = ActivityAuthorizationInfo().areActivitiesEnabled

    var body: some View {
        List {
            Section {
                Toggle("Laufende Antworten anzeigen", isOn: $enabled)
                    .disabled(!FoldWidgetAvailability.installed && !enabled)
                if !FoldWidgetAvailability.installed {
                    Label("Die Widget-Erweiterung fehlt. Behalte beim Signieren die App-Erweiterungen bei.", systemImage: "exclamationmark.triangle")
                } else if !authorized {
                    Label("Live-Aktivitäten sind in iOS deaktiviert oder nicht verfügbar.", systemImage: "info.circle")
                    Button("iOS-Einstellungen öffnen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                } else if enabled && !warning.isEmpty {
                    Text(warning).font(.footnote)
                }
                if enabled && locked {
                    Text("Wenn die App-Sperre greift, endet die Anzeige.").font(.footnote)
                }
            } header: {
                Text("Sperrbildschirm und Dynamic Island")
            } footer: {
                Text("Zeigt auf unterstützten Geräten Status und Laufzeit längerer Antworten. Nachrichten, Dateien und Modellnamen bleiben in der App. Temporäre Chats sind ausgeschlossen. iOS kann die Verarbeitung im Hintergrund anhalten.")
            }
            Section {
                Label("Halte den Finger auf den Home-Bildschirm und wähle „Bearbeiten“ und „Widget hinzufügen“.", systemImage: "plus.square.dashed")
                Label("Suche nach TensorFold. Das kleine Widget öffnet den Chat. Im mittleren erreichst du auch Modelle und Einstellungen.", systemImage: "square.grid.2x2")
                Label("Den Schnellzugriff kannst du auch beim Anpassen des Sperrbildschirms auswählen.", systemImage: "lock")
            } header: {
                Text("Widgets hinzufügen")
            } footer: {
                Text("Ein Tipp öffnet nur den gewählten Bereich. Die App-Sperre bleibt wirksam.")
            }
        }
        .navigationTitle("Widgets").navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { authorized = ActivityAuthorizationInfo().areActivitiesEnabled }
        }
    }
}
