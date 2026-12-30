import SwiftUI
import UserNotifications

final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           response.notification.request.identifier.hasPrefix("tf.timer.") {
            UserDefaults.standard.set(true, forKey: "tf.openTimers")
        }
        completionHandler()
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.identifier.hasPrefix("tf.timer.") ? [.banner, .sound] : [])
    }
}

private struct TimedNote: Identifiable, Codable {
    let id: String
    let body: String
    let due: Date
}

struct CommandCenterView: View {
    @EnvironmentObject private var engine: EngineManager
    @EnvironmentObject private var voice: VoiceManager
    @Environment(\.dismiss) private var dismiss
    @State private var pending = [TimedNote]()
    @State private var result = ""
    @State private var saving = false
    @State private var hideText = true
    let original: String
    let threadID: UUID
    let suggested: String?
    private var command: ChatCommand? {
        if let suggested { return ChatCommand(name: "/merke", argument: suggested) }
        return ChatCommand.parse(original)
    }

    var body: some View {
        List {
            if command?.name == "/funktionen" || command?.name == "/hilfe" || command == nil {
                Section("Was ich kann") {
                    Text(engine.featureStatus).font(.subheadline)
                    ForEach(TensorFoldFeatures.topics, id: \.title) { topic in
                        DisclosureGroup(topic.title) {
                            Text(topic.instructions).font(.subheadline).textSelection(.enabled)
                        }
                    }
                    Text("Du startest Python und bestätigst Änderungen. Eine Funktion in der App erteilt dem Chat keinen Gerätezugriff.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let command, command.name != "/hilfe", command.name != "/funktionen" {
                Section(command.name) {
                    if threadID != engine.activeThreadId || original != engine.composerDraft {
                        Text("Der Entwurf hat sich geändert. Öffne den Befehl erneut.")
                    } else { controls(command) }
                }
            }
            if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
            if !pending.isEmpty {
                Section("Erinnerungen auf diesem Gerät") {
                    ForEach(pending) { item in
                        VStack(alignment: .leading) {
                            Text(item.body)
                            Text(item.due.formatted()).font(.caption).foregroundStyle(.secondary)
                        }.swipeActions {
                            Button("Entfernen", role: .destructive) {
                                do {
                                    let next = pending.filter { $0.id != item.id }
                                    try AssistantFiles.write(next, file: "Timer")
                                    pending = next
                                    let center = UNUserNotificationCenter.current()
                                    center.removePendingNotificationRequests(withIdentifiers: [item.id])
                                    center.removeDeliveredNotifications(withIdentifiers: [item.id])
                                } catch { result = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            Section {
                example("/merke ", "Eine persönliche Notiz speichern")
                example("/live ", "iPhone-Aktionen planen und live verfolgen")
                example("/erinnere 10m ", "Erinnerung planen, auch mit h oder d")
                example("/web ", "Einmalige Websuche mit Vorschau")
                example("/deep ", "Deep Research mit Vergleich und Belegen")
                example("/wissen", "Lokale Wissenssammlung")
                example("/obsidian ", "Dashboard oder Suche im Vault")
                example("/notiz ", "Obsidian-Notiz vorbereiten")
                example("/projekte", "Projektboard anzeigen")
                example("/tag", "Tagesplanung öffnen")
                example("/woche", "Wochenprüfung öffnen")
                example("/python ", "Python-Code lokal prüfen und ausführen")
                example("/diagramm", "Daten als Diagramm darstellen")
                example("/aufgaben", "Warteschlange öffnen")
                example("/compact", "Qwen4-Verlauf zusammenfassen")
            } header: { Text("Kurzbefehle") } footer: {
                Text("Tippe auf einen Befehl, um ihn vor dem Entwurf einzusetzen. Erst beim Absenden öffnet sich die passende Funktion.")
            }
        }
        .navigationTitle("Kurzbefehle").navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
    }

    @ViewBuilder private func controls(_ cmd: ChatCommand) -> some View {
        if engine.isTemporary {
            Text("Im temporären Chat sind diese Befehle deaktiviert.")
        } else if cmd.name == "/merke" {
            Text(cmd.argument.isEmpty ? "Ergänze nach /merke den Inhalt der Notiz." : cmd.argument)
            if let project = engine.activeProject {
                Button("Für „\(project)“ speichern") { remember(cmd.argument, project: project) }
                    .disabled(cmd.argument.isEmpty || cmd.argument.count > 480)
            }
            Button("Für alle Chats speichern") { remember(cmd.argument, project: nil) }
                .disabled(cmd.argument.isEmpty || cmd.argument.count > 480)
            Text("Bis zu 480 Zeichen. Feste Notizen können in zukünftige Anfragen an das aktivierte Modell einfließen, auch im PC-Modus.").font(.footnote)
        } else if cmd.name == "/erinnere" {
            if let reminder = cmd.reminder {
                Text(reminder.body)
                Text("In \(Int(reminder.delay / 60)) Minuten")
                Toggle("Text auf Sperrbildschirm verbergen", isOn: $hideText)
                if hideText { Text("Die Mitteilung enthält nur einen Hinweis. Den Text findest du hier unter „Kurzbefehle“, bis du ihn entfernst.").font(.footnote) }
                Button("Erinnerung einrichten") { schedule(reminder.delay, reminder.body) }.disabled(saving)
            } else { Text("Beispiel für eine Erinnerung in zehn Minuten\n/erinnere 10m Pause machen\n\nBis zu 30 Tage und 250 Zeichen.") }
        } else if cmd.name == "/web" || cmd.name == "/deep" {
            let deep = cmd.name == "/deep"
            if deep {
                Text("Deep Research").font(.headline)
                if let plan = try? DeepResearch.plan(cmd.argument) {
                    ForEach(plan, id: \.self) { query in Text(verbatim: query).font(.footnote).textSelection(.enabled) }
                }
                Text("Eine zusätzliche Suche prüft Lücken mit Begriffen aus deiner Anfrage. Bis zu acht öffentliche HTTPS-Seiten werden gelesen. Nur die öffentliche Frage gehört hierhin.").font(.footnote)
            } else {
            Text(cmd.argument)
            Text("Nur die oben gezeigten Suchbegriffe gehen an FreeSerp. Direkte HTTPS-Links öffnet die App selbst. Der bisherige Webmodus bleibt erhalten.").font(.footnote)
            }
            Button(deep ? "Recherche starten" : "Einmal online suchen") {
                do {
                    let mode: SearchMode = deep ? .deep : .web
                    _ = try FoldSearch.parts(cmd.argument, mode: mode)
                    engine.sendPrompt(cmd.argument, voice: voice, queuedSearch: mode, forceSearch: true)
                    if engine.isGenerating { clearCommand(); dismiss() }
                } catch { result = error.localizedDescription }
            }.disabled(engine.isGenerating || !engine.canChat || engine.isRemoteMode || cmd.argument.isEmpty)
            if engine.isRemoteMode || !engine.canChat { Text("Lade hierfür ein lokales Modell und deaktiviere den PC-Modus.") }
        } else if cmd.name == "/compact" {
            Button("Verlauf zusammenfassen") {
                engine.compactHistoryNow()
                if engine.isGenerating { clearCommand(); dismiss() }
            }.disabled(!engine.canChat || engine.isGenerating || engine.usingGGUF || engine.isRemoteMode || engine.messages.count < 4)
            Text("Erfordert mindestens zwei Gesprächsrunden mit einem lokal geladenen TensorFold-Qwen4-Modell.").font(.footnote)
        }
    }

    private func example(_ key: String, _ detail: String) -> some View {
        Button {
            let tail = ChatCommand.parse(engine.composerDraft)?.argument ?? engine.composerDraft
            let separator = key.hasSuffix(" ") || tail.isEmpty ? "" : " "
            engine.composerDraft = key + separator + tail
            dismiss()
        } label: {
            VStack(alignment: .leading) {
                Text(key).font(.body.monospaced())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }.disabled(engine.isTemporary || saving)
    }
    private func clearCommand() {
        if suggested == nil && threadID == engine.activeThreadId && engine.composerDraft == original {
            engine.composerDraft = ""
        }
    }
    private func remember(_ text: String, project: String?) {
        guard !engine.preferences.notes.contains(where: { $0.text == text && $0.project == project }) else {
            result = "Diese Notiz gibt es bereits."; return
        }
        engine.preferences.notes.insert(PersonalNote(text: text, project: project, permanent: true), at: 0)
        clearCommand()
        dismiss()
    }
    private func refresh() async {
        do { pending = try AssistantFiles.read("Timer", fallback: [TimedNote]()).sorted { $0.due < $1.due } }
        catch { result = "Die lokalen Erinnerungen konnten nicht geladen werden." }
    }
    private func schedule(_ delay: TimeInterval, _ body: String) {
        saving = true
        Task {
            defer { saving = false }
            let center = UNUserNotificationCenter.current()
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    result = "Aktiviere Mitteilungen für TensorFold in iOS."; return
                }
                let note = UNMutableNotificationContent()
                note.title = "TensorFold"
                note.body = hideText ? "Deine Erinnerung ist fällig." : body
                note.sound = .default
                let request = UNNotificationRequest(identifier: "tf.timer." + UUID().uuidString, content: note,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
                var updated = try AssistantFiles.read("Timer", fallback: [TimedNote]())
                guard updated.filter({ $0.due > Date() }).count < 48 else { result = "Maximal 48 aktive Erinnerungen."; return }
                updated.append(TimedNote(id: request.identifier, body: body, due: Date().addingTimeInterval(delay)))
                try await center.add(request)
                do { try AssistantFiles.write(updated, file: "Timer") }
                catch {
                    center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                    throw error
                }
                clearCommand()
                await refresh()
                dismiss()
            } catch { result = error.localizedDescription }
        }
    }
}
