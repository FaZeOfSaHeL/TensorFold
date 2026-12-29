import SwiftUI
import UserNotifications
import CryptoKit
import LocalAuthentication

enum ToolCatalog {
    static let names = [
        "run_javascript": "JavaScript ausführen", "get_device_info": "Geräteinfos und Uhrzeit",
        "read_clipboard": "Zwischenablage lesen", "write_clipboard": "Zwischenablage ändern",
        "notes_read": "App-Notizen lesen", "notes_list": "App-Notizen auflisten",
        "notes_write": "App-Notizen ändern", "calendar_events": "Kalender lesen",
        "create_reminder": "Erinnerung anlegen", "run_shortcut": "Kurzbefehl starten"
    ]
}

struct SettingsHub: View {
    @EnvironmentObject private var engine: EngineManager
    @AppStorage("tf.theme") private var theme = "System"
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image("FoldMark").resizable().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(engine.preferences.name).font(.title3.bold())
                            Text(engine.chatModelLabel).font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 4)
                    NavigationLink { PersonalView() } label: { Label("Assistent und Gedächtnis", systemImage: "brain.head.profile") }
                    NavigationLink { TaskQueueView() } label: { Label("Aufgaben", systemImage: "list.bullet.rectangle").badge(engine.pendingCount) }
                    NavigationLink { VoicePreferencesView() } label: { Label("Stimme und Sprache", systemImage: "waveform") }
                    Picker("Darstellung", selection: $theme) {
                        ForEach(["System", "Hell", "Dunkel"], id: \.self) { Text($0) }
                    }
                }
                Section("Verbindungen und Widgets") {
                    NavigationLink { ObsidianView() } label: { Label("Obsidian", systemImage: "diamond") }
                    NavigationLink { KnowledgeShelfView() } label: { Label("Wissensablage", systemImage: "books.vertical") }
                    NavigationLink { TableAnalysisView(text: "") } label: { Label("Tabellen und Diagramme", systemImage: "chart.bar.xaxis") }
                    NavigationLink { CloudSyncView() } label: { Label("iCloud Drive und Chat-Sync", systemImage: "icloud") }
                    NavigationLink { GitHubWorkspaceView() } label: { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                    NavigationLink { WidgetPreferencesView() } label: { Label("Widgets und Live-Aktivitäten", systemImage: "rectangle.3.group") }
                }
                Section("Modelle und Geräte") {
                    NavigationLink { PerformanceView() } label: { Label("Leistung und Verbrauch", systemImage: "gauge.with.dots.needle.67percent") }
                    NavigationLink { ModelComparisonView() } label: { Label("Modelle vergleichen", systemImage: "square.stack.3d.up") }
                    NavigationLink { PCConnectionView() } label: { Label("PC verbinden", systemImage: "desktopcomputer") }
                    NavigationLink { ProbeView() } label: { Label("Gerät testen", systemImage: "stethoscope") }
                }
                Section("Daten und Zugriff") {
                    NavigationLink { DeviceAccessView() } label: { Label("Gerätezugriff", systemImage: "iphone") }
                    NavigationLink { PythonConsoleView() } label: { Label("Python-Konsole", systemImage: "chevron.left.forwardslash.chevron.right") }
                    NavigationLink { PrivacyOptions() } label: { Label("Schutz und Werkzeuge", systemImage: "lock.shield") }
                    NavigationLink { BackupCenterView() } label: { Label("Chat-Sicherungen", systemImage: "externaldrive") }
                    NavigationLink { VersionView() } label: { Label("Version und Updates", systemImage: "arrow.down.circle") }
                }
            }.navigationTitle("Einstellungen")
        }
    }
}

struct TaskQueueView: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            Section {
                Toggle("Warteschlange pausieren", isOn: $engine.queue.paused)
                    .onChange(of: engine.queue.paused) { _, flag in if !flag { engine.scheduleNextPrompt() } }
                if engine.isGenerating {
                    Button("Laufende Antwort stoppen", role: .destructive) { engine.cancelGeneration() }
                }
            } footer: {
                Text("Textaufgaben laufen der Reihe nach im zugehörigen Chat mit demselben Modell. Öffne diesen Chat im Vordergrund. Nach einem Neustart oder Fehler kannst du hier fortsetzen.")
            }
            if engine.queue.items.isEmpty {
                ContentUnavailableView("Keine offenen Aufgaben", systemImage: "checkmark.circle", description: Text("Während einer Antwort kannst du schon die nächste Nachricht abschicken."))
            }
            ForEach(engine.queue.items) { item in
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.text).lineLimit(4).textSelection(.enabled)
                    Text((engine.allThreads.first { $0.id == item.thread }?.title ?? "Neuer Chat") + " · " + item.route.components(separatedBy: " · ").prefix(2).joined(separator: " · ") + " · " + item.search)
                        .font(.caption).foregroundStyle(.secondary)
                    if item.stage == .running { ProgressView("In Arbeit …") }
                    else {
                        if !engine.isGenerating && !engine.hasPendingDraft && !engine.isTemporary && engine.activeThreadId == item.thread {
                            Button("Als Entwurf übernehmen") {
                                engine.composerDraft = item.text
                                engine.queue.items.removeAll { $0.id == item.id }
                                engine.selectedTab = 2
                                dismiss()
                            }.buttonStyle(.borderless)
                        }
                        HStack {
                            if item.stage == .interrupted {
                                Button("Erneut versuchen") {
                                    guard let i = engine.queue.items.firstIndex(where: { $0.id == item.id }) else { return }
                                    engine.queue.items[i].stage = .waiting
                                    engine.queue.paused = false
                                    engine.scheduleNextPrompt()
                                }
                            } else {
                                Button("Vorrang") {
                                    guard let i = engine.queue.items.firstIndex(where: { $0.id == item.id }) else { return }
                                    engine.queue.items.move(fromOffsets: IndexSet(integer: i), toOffset: 0)
                                    engine.scheduleNextPrompt()
                                }
                            }
                            Spacer()
                            Button("Entfernen", role: .destructive) { engine.queue.items.removeAll { $0.id == item.id } }
                        }.buttonStyle(.borderless)
                    }
                }.padding(.vertical, 3)
            }
        }.navigationTitle("Aufgaben").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PersonalView: View {
    @EnvironmentObject private var engine: EngineManager
    @State private var draft = ""
    @State private var editing: UUID?
    @State private var projectOnly = false
    @State private var permanent = false
    var body: some View {
        Form {
            Section("Assistent") {
                TextField("Name", text: $engine.preferences.name)
                TextField("Wie soll ich antworten?", text: $engine.preferences.instructions, axis: .vertical)
                    .lineLimit(3...10)
                Button("Als Profil speichern") {
                    let current = AssistantPreset(name: engine.preferences.name, instructions: engine.preferences.instructions)
                    var saved = engine.preferences.presets ?? []
                    saved.removeAll { $0.name == current.name }
                    saved.insert(current, at: 0)
                    engine.preferences.presets = saved
                }.disabled(engine.preferences.name.isEmpty || engine.preferences.name.count > 60 || engine.preferences.instructions.count > 1200)
                ForEach(engine.preferences.presets ?? []) { preset in
                    Button {
                        engine.preferences.name = preset.name
                        engine.preferences.instructions = preset.instructions
                    } label: { Label(preset.name, systemImage: "person.crop.circle") }
                    .swipeActions {
                        Button("Löschen", role: .destructive) { engine.preferences.presets?.removeAll { $0.id == preset.id } }
                    }
                }
            }
            Section {
                Toggle("Notizen einbeziehen", isOn: $engine.preferences.useNotes)
                Toggle("Semantisches Gedächtnis für persönliche Notizen", isOn: Binding(get: { engine.preferences.useSimilarity ?? true }, set: { engine.preferences.useSimilarity = $0 }))
                    .disabled(!engine.preferences.useNotes)
                TextField("Was soll ich mir merken?", text: $draft, axis: .vertical).lineLimit(2...5)
                if let project = engine.activeProject {
                    Toggle("Nur für „\(project)“", isOn: $projectOnly)
                }
                Toggle("Immer berücksichtigen", isOn: $permanent)
                Button(editing == nil ? "Notiz speichern" : "Änderung speichern") {
                    let note = PersonalNote(id: editing ?? UUID(), text: draft, project: projectOnly ? engine.activeProject : nil, permanent: permanent)
                    engine.preferences.notes.removeAll { $0.id == note.id }
                    engine.preferences.notes.insert(note, at: 0)
                    draft = ""; editing = nil; projectOnly = false; permanent = false
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 480)
            } footer: {
                Text("Die KI erhält bis zu acht Notizen mit insgesamt höchstens 1.600 Zeichen. Feste Notizen haben Vorrang. Andere werden über gemeinsame Wörter mit deiner Frage gefunden. Optional vergleicht iOS auch die Bedeutung, sofern ein passendes Sprachmodell auf dem Gerät verfügbar ist. Bereits im Chat verwendete Informationen können im Verlauf bleiben.")
            }
            Section("Für diesen Chat verfügbar") {
                ForEach(engine.preferences.notes.filter { $0.project == nil || $0.project == engine.activeProject }) { note in
                    Button {
                        editing = note.id; draft = note.text; projectOnly = note.project != nil; permanent = note.permanent
                    } label: {
                        VStack(alignment: .leading) {
                            Text(note.text).foregroundStyle(.primary)
                            Text((note.project ?? "Alle Projekte") + (note.permanent ? " · Fest" : " · Bei Bedarf")).font(.caption)
                        }
                    }.swipeActions {
                        Button("Löschen", role: .destructive) {
                            engine.preferences.notes.removeAll { $0.id == note.id }
                            if editing == note.id { editing = nil; draft = "" }
                        }
                    }
                }
            }
        }.navigationTitle("Assistent").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrivacyOptions: View {
    @EnvironmentObject private var engine: EngineManager
    @AppStorage("tf.lock") private var locked = false
    @State private var warning = ""
    var body: some View {
        Form {
            Section {
                Toggle("App mit Face ID oder Code sperren", isOn: Binding(get: { locked }, set: { value in
                    Task {
                        do {
                            if try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "App-Sperre ändern") { locked = value }
                        } catch { warning = "Änderung der Sperre abgebrochen." }
                    }
                }))
                Toggle("Bei fertiger Antwort benachrichtigen", isOn: Binding(get: { engine.preferences.notify }, set: { value in
                    if !value { engine.preferences.notify = false; return }
                    Task {
                        let permitted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        engine.preferences.notify = permitted == true
                        if permitted != true { warning = "Mitteilungen sind in iOS nicht erlaubt." }
                    }
                }))
                if !warning.isEmpty { Text(warning).font(.footnote) }
            } footer: {
                Text("Die Sperre schützt die Ansicht in der App. Dateien und exportierte Sicherungen bleiben separat zugänglich. iOS kann die Ausführung im Hintergrund anhalten.")
            }
            Section {
                Toggle("Lokale Werkzeuge", isOn: $engine.toolsEnabled)
                ForEach(ToolCatalog.names.keys.sorted(), id: \.self) { key in
                    Toggle(ToolCatalog.names[key] ?? key, isOn: Binding(get: { !engine.preferences.disabledTools.contains(key) }, set: { on in
                        if on { engine.preferences.disabledTools.remove(key) }
                        else { engine.preferences.disabledTools.insert(key) }
                    })).disabled(!engine.toolsEnabled)
                }
            } footer: {
                Text("Im Modus „Nachfragen“ bestätigst du jedes Werkzeug. „Alle iOS-Freigaben“ erlaubt Geräteinfos direkt. Weitere Aktionen brauchen deine Bestätigung. Mit Webquellen oder angehängten Dokumenten sind Werkzeuge für die Anfrage gesperrt. Die Websuche stellst du direkt im Chat ein.")
            }
        }.navigationTitle("Schutz und Werkzeuge").navigationBarTitleDisplayMode(.inline)
    }
}

private struct PerformanceView: View {
    @EnvironmentObject private var engine: EngineManager
    var body: some View {
        Form {
            Section {
                Picker("Energieprofil", selection: $engine.preferences.energy) {
                    ForEach(["Automatisch", "Sparsam", "Leistung"], id: \.self) { Text($0) }
                }
                LabeledContent("Kontext", value: "\(engine.currentContextPos) / \(engine.currentContextCapacity) Token")
                LabeledContent("Stromsparmodus", value: ProcessInfo.processInfo.isLowPowerModeEnabled ? "An" : "Aus")
                LabeledContent("Temperatur", value: heat)
                Toggle("Letztes Modell automatisch laden", isOn: $engine.autoLoadLastModel)
                Toggle("Kontext automatisch kürzen", isOn: $engine.autoCompactEnabled)
            } footer: {
                Text("Sparsam begrenzt lokale Antworten auf 768 Token. Automatisch nutzt diese Grenze im Stromsparmodus. Bei starker Wärme gelten immer höchstens 384 Token. Änderungen greifen ab der nächsten Antwort.")
            }
            Section("Lokale Antworten") {
                Stepper("Bis zu \(engine.maxNewTokens) Token", value: $engine.maxNewTokens, in: 128...16384, step: 128)
                Toggle("Denkmodus", isOn: $engine.enableThinking)
                Text("Kreativität · \(engine.temperature, specifier: "%.2f")")
                Slider(value: $engine.temperature, in: 0...1.5, step: 0.05)
            }
        }.navigationTitle("Leistung").navigationBarTitleDisplayMode(.inline)
    }
    private var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Heiß"
        case .critical: return "Kritisch"
        @unknown default: return "Unbekannt"
        }
    }
}

private struct ModelComparisonView: View {
    @EnvironmentObject private var engine: EngineManager
    @State private var checks = [String: String]()
    @State private var busy = false
    var body: some View {
        List {
            if engine.localModels.isEmpty { Text("Im Tab „Modelle“ kannst du ein Modell hinzufügen.") }
            ForEach(engine.localModels.sorted { engine.preferences.favorites.contains($0.id) && !engine.preferences.favorites.contains($1.id) }) { model in
                Section {
                    Text(model.name).font(.headline)
                    LabeledContent("Größe", value: ByteCountFormatter.string(fromByteCount: Int64(clamping: model.totalBytes), countStyle: .file))
                    LabeledContent("Dateien", value: String(model.fileCount))
                    LabeledContent("Bildanalyse", value: model.hasVisionShard ? "Ja" : "Nein")
                    Button(engine.preferences.favorites.contains(model.id) ? "Favorit entfernen" : "Als Favorit markieren") {
                        if engine.preferences.favorites.contains(model.id) { engine.preferences.favorites.remove(model.id) }
                        else { engine.preferences.favorites.insert(model.id) }
                    }
                    Button("SHA-256 je Datei berechnen") {
                        busy = true
                        Task {
                            let path = model.path
                            checks[model.id] = await Task.detached(priority: .utility) { Self.hashes(path) }.value
                            busy = false
                        }
                    }.disabled(busy || engine.isGenerating)
                    if let result = checks[model.id] { Text(result).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }
            if busy { ProgressView("Dateien werden gelesen …") }
        }.navigationTitle("Modellvergleich").navigationBarTitleDisplayMode(.inline)
    }
    nonisolated static func hashes(_ path: URL) -> String {
        let access = path.startAccessingSecurityScopedResource()
        defer { if access { path.stopAccessingSecurityScopedResource() } }
        do {
            let urls = path.pathExtension.lowercased() == "gguf" ? [path] : try FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
            var lines = [String]()
            for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                var hash = SHA256()
                while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
                lines.append(url.lastPathComponent + "\n" + hash.finalize().map { String(format: "%02x", $0) }.joined())
            }
            return lines.joined(separator: "\n\n")
        } catch { return "Dateien konnten nicht vollständig gelesen werden." }
    }
}

private struct VersionView: View {
    @State private var result = ""
    @State private var available: URL?
    private let installed = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 27
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.1"
    private let root = "https://raw.githubusercontent.com/FaZeOfSaHeL/TensorFold/refs/heads/test/tensorfold-0.7.1/"
    var body: some View {
        Form {
            Section("Installiert") { Text("TensorFold \(version) · Build \(installed)") }
            Section {
                Button("Auf GitHub nach Updates suchen") {
                    Task {
                        available = nil
                        result = "Prüfe Version …"
                        do {
                            let url = URL(string: root + "version.json")!
                            let (data, response) = try await URLSession.shared.data(from: url)
                            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                            let release = try JSONDecoder().decode(Release.self, from: data)
                            if release.build > installed {
                                result = "Build \(release.build) verfügbar\nSHA-256\n" + release.sha256
                                if release.filename.range(of: #"^TensorFold-[0-9.]+-Build[0-9]+-ESign\.ipa$"#, options: .regularExpression) != nil {
                                    available = URL(string: root + release.filename)
                                }
                            } else { result = "Du verwendest die aktuelle Testversion." }
                        } catch { result = "Keine Versionsdaten verfügbar." }
                    }
                }
                if !result.isEmpty { Text(result).textSelection(.enabled) }
                if let available { Link("IPA für ESign öffnen", destination: available) }
                Link("Quellcode ansehen", destination: URL(string: "https://github.com/FaZeOfSaHeL/TensorFold/tree/test/tensorfold-0.7.1")!)
            } footer: { Text("Nur auf Anfrage verbindet sich die Versionsprüfung mit GitHub. Du signierst und installierst die IPA wie gewohnt selbst.") }
        }.navigationTitle("Updates")
    }
    struct Release: Decodable { let build: Int; let filename: String; let sha256: String }
}
