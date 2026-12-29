import SwiftUI
import UniformTypeIdentifiers

struct VaultCitationRow: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    let mark: VaultCitation
    let number: Int
    let path: String
    var body: some View {
        Button {
            visible = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "[N\(number)] \(path)").multilineTextAlignment(.leading)
                Label("Fundstelle prüfen · ab Zeile \(mark.line)" + (mark.semantic ? " · semantisch" : ""),
                      systemImage: "doc.text.magnifyingglass").foregroundStyle(.secondary)
            }.font(.caption)
        }
        .sheet(isPresented: $visible) {
            VaultEvidenceSheet(mark: mark, path: path).environmentObject(engine)
        }
        .onChange(of: phase) { _, value in if value == .background { visible = false } }
    }
}

private struct VaultEvidenceSheet: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var result: ObsidianIndex.Located?
    @State private var before: String?
    @State private var target: URL?
    @State private var error = ""
    let mark: VaultCitation
    let path: String
    private var allowed: Bool {
        engine.isUnlocked && !engine.isTemporary && engine.deviceAccess.mode != .off && engine.obsidian.enabled
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Notiz") { Text(verbatim: path).font(.footnote) }
                if let result, allowed {
                    Section {
                        if result.sameFile {
                            Label("Datei seit der Antwort unverändert", systemImage: "checkmark.seal")
                        } else if result.samePassage {
                            Label("Die Notiz wurde bearbeitet. Die Fundstelle ist weiterhin vorhanden.", systemImage: "doc.badge.clock")
                        } else {
                            Label("Geänderte Quelle. Die ursprüngliche Stelle wurde nicht exakt wiedergefunden. Prüfe den heutigen Text.", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                        if let target {
                            Button("In Obsidian öffnen") {
                                guard allowed else { return }
                                openURL(target) { ok in if !ok { error = "Obsidian konnte das Ziel nicht öffnen." } }
                            }
                        }
                    }
                    if !result.sameFile {
                        Section("Beim Antworten · ab Zeile \(mark.line)") {
                            if let before { Text(verbatim: before).textSelection(.enabled) }
                            else { Text("Der frühere Auszug ist nicht mehr im Arbeitsspeicher. Im Chat bleibt nur ein Prüfwert.").foregroundStyle(.secondary) }
                        }
                    }
                    Section("Aktuell · ab Zeile \(result.line)") {
                        if let heading = result.heading { Text(verbatim: heading).bold() }
                        Text(verbatim: result.text).textSelection(.enabled)
                    }
                } else if error.isEmpty { ProgressView("Prüfe Fundstelle …") }
                if !error.isEmpty { Text(verbatim: error).foregroundStyle(.orange) }
            }
            .navigationTitle("Quelle prüfen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task {
                do {
                    guard allowed else { throw CocoaError(.fileReadNoPermission) }
                    let (current, old, destination) = try await engine.obsidian.verify(mark, path: path)
                    guard allowed else { throw CancellationError() }
                    result = current
                    before = old
                    target = destination
                } catch { self.error = "Notiz nicht verfügbar. Prüfe die Datei und die Ordnerfreigabe." }
            }
        }
    }
}

struct ObsidianView: View {
    @EnvironmentObject private var engine: EngineManager
    var reply: String? = nil

    var body: some View {
        ObsidianPanel(access: engine.deviceAccess, knowledge: engine.obsidian, reply: reply)
    }
}

private struct ObsidianPanel: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject var access: DeviceAccess
    @ObservedObject var knowledge: ObsidianKnowledge
    @State private var addKnowledge = false
    let reply: String?
    @State private var choosing = false
    @State private var session = UUID()
    @State private var request = UUID()
    @State private var working = false
    @State private var saving = false
    @State private var files = [String]()
    @State private var filter = ""
    @State private var selected = ""
    @State private var preview = ""
    @State private var warning = ""
    @State private var savedPath = ""
    @State private var title = ""
    @State private var draft = ""
    @State private var destination: UUID?
    @State private var confirm = false
    @State private var exporting = false
    @State private var started = false

    private var filtered: [String] {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? files : files.filter { $0.localizedCaseInsensitiveContains(term) }
    }
    private var canAttach: Bool {
        !working && !preview.isEmpty && engine.composerDocument == nil && engine.composerImage == nil &&
            engine.activeThreadId == destination && access.vault != nil && engine.isUnlocked && !engine.isTemporary
    }
    private var validDraft: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving && engine.isUnlocked
    }
    var body: some View {
        ScrollViewReader { reader in
            contents
                .onChange(of: selected) { _, path in
                    if !path.isEmpty { reader.scrollTo("vault.preview", anchor: .top) }
                }
                .onChange(of: savedPath) { _, path in
                    if !path.isEmpty { reader.scrollTo("vault.saved", anchor: .top) }
                }
        }
    }

    private var contents: some View {
        List {
            knowledgeSection
            connection
            if !warning.isEmpty { Section { Text(warning).foregroundStyle(.orange).textSelection(.enabled) } }
            if let vault = access.vault, !engine.isTemporary && access.mode != .off {
                Section {
                    Picker("Modus", selection: $exporting) {
                        Text("Notizen").tag(false)
                        Text("Speichern").tag(true)
                    }.pickerStyle(.segmented).disabled(saving)
                }
                if exporting {
                    exportForm(vault)
                } else {
                    if working { Section { ProgressView("Lese Vault …") } }
                    if !selected.isEmpty { notePreview(vault) }
                    noteList(vault)
                }
            }
        }
        .navigationTitle("Obsidian")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            if !started {
                started = true
                destination = engine.activeThreadId
                if let reply {
                    exporting = true
                    title = "TensorFold – Antwort"
                    draft = reply
                }
            }
        }
        .onChange(of: access.vault?.id, initial: true) { _, _ in
            request = UUID()
            files = []; filter = ""; selected = ""; preview = ""; savedPath = ""; warning = ""
            working = false
            if let vault = access.vault, !engine.isTemporary { refresh(vault) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            guard engine.isUnlocked, !engine.isTemporary, access.session == session else { return }
            do {
                let url = try result.get()
                if addKnowledge {
                    try knowledge.add(url)
                    Task { _ = try? await knowledge.find("", budget: 0) }
                } else { try access.connect(url, asVault: true) }
            }
            catch let error as CocoaError where error.code == .userCancelled { }
            catch { warning = "Ordner nicht verfügbar. Wähle den Ordner deines Vaults in der Dateien-App." }
        }
        .interactiveDismissDisabled(saving)
    }

    @ViewBuilder private var knowledgeSection: some View {
        if !engine.isTemporary && access.mode != .off {
            Section {
                if !knowledge.sources.isEmpty {
                    Toggle("Automatisch als Wissen nutzen", isOn: Binding(
                        get: { knowledge.enabled }, set: { knowledge.setEnabled($0) }
                    )).tint(.purple).disabled(engine.isGenerating || knowledge.working)
                    Toggle("Deep Research lokal mit Notizen vergleichen", isOn: Binding(
                        get: { knowledge.compareResearch }, set: { knowledge.setCompare($0) }
                    )).tint(.purple).disabled(engine.isGenerating || knowledge.working)
                    Text("Nur deine eingegebene Suchfrage wird online recherchiert. Die ausgewählten Notizauszüge werden auf dem Gerät mit den Webquellen verglichen.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Semantisches Gedächtnis", isOn: Binding(
                        get: { knowledge.semantic }, set: { knowledge.setSemantic($0) }
                    )).tint(.purple).disabled(engine.isGenerating || knowledge.working)
                    Text("Vergleicht Themen, Begriffe und deutsche Synonyme auf diesem Gerät. Das erste Einlesen kann länger dauern. Die Treffer sind Vorschläge.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Lokales Modell von MinishLab. Die bearbeiteten Substantivgruppen aus [OpenThesaurus](https://www.openthesaurus.de/about/download) stehen unter [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).")
                        .font(.caption2).foregroundStyle(.secondary)
                    TextField("Dein Name im Wiki (optional)", text: Binding(
                        get: { knowledge.subject }, set: { knowledge.setSubject($0) }
                    )).autocorrectionDisabled().disabled(engine.isGenerating || knowledge.working)
                    Text("So findet „Was weißt du über mich?“ auch deine persönliche Seite.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(knowledge.sources) { source in
                        NavigationLink {
                            NotebookView(source: source, capture: false, leave: { dismiss() })
                        } label: { Label("Dashboard · " + source.name, systemImage: "square.grid.2x2") }
                        HStack {
                            Button {
                                do { try knowledge.manual(source, access: access) }
                                catch { warning = "Ordner nicht erreichbar. Bitte erneut auswählen." }
                            } label: { Label(source.name, systemImage: "folder") }
                            Spacer()
                            Button("Entfernen", role: .destructive) { knowledge.forget(source.id) }
                        }.buttonStyle(.borderless).disabled(engine.isGenerating || knowledge.working || saving)
                    }
                }
                Button {
                    session = access.session
                    addKnowledge = true
                    choosing = true
                } label: {
                    Label(knowledge.sources.isEmpty ? "Vault als Wissen hinzufügen" : "Weiteren Vault hinzufügen",
                          systemImage: "folder.badge.plus")
                }.disabled(engine.isGenerating || knowledge.working || saving)
                if !knowledge.issue.isEmpty { Text(knowledge.issue).foregroundStyle(.orange).font(.footnote) }
                if knowledge.enabled && !knowledge.progress.isEmpty {
                    HStack {
                        if knowledge.working { ProgressView() }
                        Text(knowledge.progress).font(.footnote)
                    }
                }
                if knowledge.enabled {
                    ForEach(knowledge.sources) { source in
                        NavigationLink {
                            WikiPanel(knowledge: knowledge, source: source)
                        } label: {
                            VStack(alignment: .leading) {
                                Label("Wiki-Pflege · " + source.name, systemImage: "books.vertical")
                                if let status = knowledge.wikiStatus[source.id] { Text(verbatim: status).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    Button("Bestand prüfen") {
                        Task { _ = try? await knowledge.find("", budget: 0) }
                    }.disabled(engine.isGenerating || knowledge.working || saving)
                }
            } header: {
                Label("Automatisches Wissen", systemImage: "diamond.fill").foregroundStyle(.purple)
            } footer: {
                Text("Hinzufügen merkt sich den Ordner auch nach einem Neustart. Bei lokalen Fragen sucht TensorFold in Markdown und in TXT unter Raw. Nur passende Auszüge gehen ans lokale Modell. Antworten können daraus zitieren. Temporäre Chats und PC-Modus sind ausgenommen. Nur bei Deep Research ist ein lokaler Vergleich optional. Entfernen löscht nur die Freigabe.")
            }
        }
    }

    private var connection: some View {
        Section {
            if engine.isTemporary {
                Text("Wechsle für Obsidian in einen normalen Chat.")
            } else if access.mode == .off {
                Button("Für diese Sitzung auf „Nachfragen“ wechseln") { access.setMode(.ask) }
            } else {
                if let folder = access.vault {
                    Label(folder.root.lastPathComponent, systemImage: "diamond.fill")
                        .font(.headline).foregroundStyle(.purple)
                }
                HStack {
                    Button(access.vault == nil ? "Vault-Ordner auswählen" : "Anderer Vault") {
                        addKnowledge = false
                        session = access.session
                        choosing = true
                    }
                    if access.vault != nil {
                        Spacer()
                        Button("Trennen", role: .destructive) { access.disconnectVault() }
                    }
                }.buttonStyle(.borderless).disabled(saving)
            }
        } header: {
            Text("Manuell lesen und speichern")
        } footer: {
            Text(access.vault == nil
                ? "Wähle den Hauptordner deines Vaults in „Dateien“. TensorFold zeigt Markdown-Dateien an. Erst deine Auswahl fügt Text in den Chat ein."
                : "Diese manuelle Freigabe endet im Hintergrund. Obsidian kann Notizen je nach deinen Einstellungen synchronisieren.")
        }
    }

    @ViewBuilder private func noteList(_ folder: DeviceFolder) -> some View {
        Section {
            HStack {
                TextField("Titel oder Pfad suchen", text: $filter).autocorrectionDisabled().textInputAutocapitalization(.never)
                Button { refresh(folder) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).accessibilityLabel("Notizen aktualisieren").disabled(working)
            }
            if filtered.isEmpty && !working {
                Text(files.isEmpty ? "Keine Markdown-Notizen gefunden." : "Keine passenden Notizen.").foregroundStyle(.secondary)
            }
            ForEach(filtered.prefix(100), id: \.self) { path in
                Button { read(path, folder) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: (path as NSString).lastPathComponent).lineLimit(1)
                        Text(verbatim: path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }.disabled(working)
            }
        } header: {
            Text("Markdown · \(files.count)")
        } footer: {
            Text("Angezeigt werden bis zu 100 Treffer. Die Suche erfasst bis zu 2.000 Notizen und 500 Einträge je Ordner.")
        }
    }

    @ViewBuilder private func notePreview(_ folder: DeviceFolder) -> some View {
        Section {
            Text(verbatim: selected).font(.headline).id("vault.preview")
            Button {
                guard canAttach, access.vault?.id == folder.id else { return }
                let limit = min(16000, max(1200, Int(engine.contextLength) * 3 / 2))
                engine.composerDocument = AttachedDocument(filename: "Obsidian · " + selected,
                    text: String(preview.prefix(limit)), pageCount: nil, wasTruncated: preview.count > limit)
                engine.selectedTab = 2
                dismiss()
            } label: { Label("An Chat anhängen", systemImage: "paperclip") }
            .disabled(!canAttach)
            if !canAttach && !working {
                Text("Prüfe, ob die Notiz Text enthält, der Chat noch offen und der Platz für einen Anhang frei ist.").font(.caption)
            }
            Button("In Obsidian öffnen") { open(selected, folder) }
            Text(verbatim: String(preview.prefix(3000))).font(.footnote).textSelection(.enabled)
        } header: { Text("Vorschau") } footer: {
            Text("Vorschau bis 3.000 Zeichen. Für die KI wird je nach Kontext ein Auszug angehängt. Es wird keine Nachricht abgeschickt.")
        }
    }

    @ViewBuilder private func exportForm(_ folder: DeviceFolder) -> some View {
        if !savedPath.isEmpty {
            Section {
                Label("Notiz gespeichert", systemImage: "checkmark.circle.fill").foregroundStyle(.green).id("vault.saved")
                Text(verbatim: savedPath).font(.footnote).textSelection(.enabled)
                Button("In Obsidian öffnen") { open(savedPath, folder) }
            }
        }
        Section {
            if !engine.messages.isEmpty && !engine.isGenerating {
                Menu("Inhalt übernehmen") {
                    Button("Gespräch als Markdown") {
                        title = "TensorFold – Chat"
                        draft = engine.messages.filter { !$0.content.isEmpty }.map {
                            "## " + ($0.role == "user" ? "Du" : "TensorFold") + "\n\n" + $0.content
                        }.joined(separator: "\n\n")
                    }
                    if let last = engine.messages.last(where: { $0.role != "user" && !$0.content.isEmpty }) {
                        Button("Letzte Antwort") { title = "TensorFold – Antwort"; draft = last.content }
                    }
                }.disabled(saving)
            }
            TextField("Titel der neuen Notiz", text: $title).disabled(saving)
            TextEditor(text: $draft).frame(minHeight: 140, maxHeight: 250).disabled(saving)
                .font(.system(.callout, design: .monospaced)).accessibilityLabel("Markdown-Inhalt")
            if saving { ProgressView("Speichere …") }
            Button { confirm = true } label: { Label("Neue Notiz speichern", systemImage: "doc.badge.plus") }
                .disabled(!validDraft)
                .confirmationDialog("In „\(folder.root.lastPathComponent)“ speichern?", isPresented: $confirm, titleVisibility: .visible) {
                    Button("Neue Markdown-Datei erstellen") { save(folder) }
                    Button("Abbrechen", role: .cancel) {}
                } message: { Text("Im Unterordner TensorFold wird eine neue Datei angelegt. Bestehende Notizen bleiben erhalten.") }
        } header: { Text("Neue Notiz") } footer: {
            Text("Prüfe den Text vor dem Speichern. Externe Bilder und Links können beim Öffnen in Obsidian Daten abrufen.")
        }
    }

    private func refresh(_ folder: DeviceFolder) {
        let token = UUID()
        request = token
        working = true
        selected = ""; preview = ""; warning = ""
        Task {
            let job = Task.detached(priority: .utility) { try ObsidianVault(folder: folder).list() }
            let result = await job.result
            guard request == token, access.vault?.id == folder.id else { return }
            working = false
            switch result {
            case .success(let paths): files = paths
            case .failure: warning = "Vault konnte nicht gelesen werden. Prüfe, ob der Ordner lokal verfügbar ist."
            }
        }
    }

    private func read(_ path: String, _ folder: DeviceFolder) {
        let token = UUID()
        request = token
        working = true; warning = ""; selected = ""; preview = ""
        Task {
            let job = Task.detached(priority: .userInitiated) { try ObsidianVault(folder: folder).read(path) }
            let result = await job.result
            guard request == token, access.vault?.id == folder.id, engine.isUnlocked else { return }
            working = false
            switch result {
            case .success(let text): preview = text; selected = path
            case .failure: warning = "Notiz nicht verfügbar. Lade sie in der Dateien-App und versuche es erneut."
            }
        }
    }

    private func save(_ folder: DeviceFolder) {
        guard access.vault?.id == folder.id, validDraft, !engine.isTemporary else { return }
        saving = true; warning = ""; savedPath = ""
        let name = title
        let text = draft
        Task {
            let job = Task.detached(priority: .userInitiated) { try ObsidianVault(folder: folder).create(title: name, text: text) }
            let result = await job.result
            saving = false
            guard access.vault?.id == folder.id, engine.isUnlocked else { return }
            switch result {
            case .success(let path):
                savedPath = path
                knowledge.scheduleWiki(force: true)
                refresh(folder)
            case .failure: warning = "Speichern fehlgeschlagen. Prüfe Titel, Schreibrechte und verfügbaren Speicher."
            }
        }
    }

    private func open(_ path: String, _ folder: DeviceFolder) {
        guard access.vault?.id == folder.id, let url = ObsidianVault(folder: folder).openURL(path) else { return }
        openURL(url) { ok in
            if !ok { warning = "Obsidian konnte die Notiz nicht öffnen. Prüfe die App und den Vault-Namen." }
        }
    }
}

private struct WikiPanel: View {
    @ObservedObject var knowledge: ObsidianKnowledge
    @EnvironmentObject private var engine: EngineManager
    let source: ObsidianKnowledge.Source
    @State private var autoConfirm = false
    @State private var applyConfirm = false
    private var allowed: Bool {
        !engine.isTemporary && engine.isUnlocked && engine.deviceAccess.mode != .off &&
        knowledge.enabled && knowledge.sources.contains(where: { $0.id == source.id })
    }
    private var locked: Bool { !allowed || knowledge.wikiWorking || knowledge.working || engine.isGenerating }
    var body: some View {
        List {
            if allowed {
                Section {
                    Toggle("Änderungen automatisch eintragen", isOn: Binding(
                        get: { knowledge.automatic(source) },
                        set: { wants in
                            if wants { autoConfirm = true }
                            else { knowledge.setAutomatic(source, false) }
                        }
                    )).disabled(locked)
                    Text("Neue Markdown- und Textquellen in Raw sowie Markdown in TensorFold und Output werden im Vordergrund geprüft. Das Original bleibt erhalten. Bei Änderungen entsteht eine neue Fassung.").font(.footnote)
                    if knowledge.wikiWorking { ProgressView("Wiki wird geprüft …") }
                    if let message = knowledge.wikiStatus[source.id] { Text(verbatim: message).font(.footnote) }
                    Button("Neu prüfen") { knowledge.checkWiki(source) }.disabled(locked)
                } header: { Text(verbatim: source.name) } footer: {
                    Text("Pro Durchlauf bis zu 24 Quellen. Die automatische Pflege läuft bei lokalen Anfragen und beim Öffnen, solange der Vault freigegeben ist.")
                }
                if let plan = knowledge.proposals[source.id] {
                    if !plan.edits.isEmpty {
                        Section {
                            ForEach(plan.edits) { edit in
                                DisclosureGroup {
                                    Text(verbatim: edit.addition).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                } label: {
                                    Label(edit.path, systemImage: edit.previous == nil ? "doc.badge.plus" : "text.append").font(.subheadline)
                                }
                            }
                            Button("Vorschlag übernehmen") { applyConfirm = true }.disabled(locked)
                        } header: { Text("Neue Seiten und Ergänzungen") }
                    }
                    Section("Prüfhinweise") {
                        if plan.issues.isEmpty { Text("Keine Hinweise in den geprüften Dateien.") }
                        ForEach(Array(plan.issues.enumerated()), id: \.offset) { _, item in
                            Text(verbatim: item).font(.footnote).textSelection(.enabled)
                        }
                    }
                }
            } else { Text("Aktiviere für diesen Vault das automatische Wissen und den Gerätezugriff.") }
        }
        .navigationTitle("Wiki-Pflege")
        .onAppear { if !locked { knowledge.checkWiki(source, automatic: true) } }
        .alert("Wiki automatisch pflegen?", isPresented: $autoConfirm) {
            Button("Abbrechen", role: .cancel) {}
            Button("Für diesen Vault aktivieren") {
                if !locked { knowledge.setAutomatic(source, true); knowledge.checkWiki(source, automatic: true) }
            }
        } message: {
            Text("TensorFold darf künftig ohne erneute Nachfrage Auszüge unter Wiki/sources erstellen und index.md, overview.md und log.md ergänzen. Auch private Inhalte können so in synchronisierte Notizen gelangen.")
        }
        .confirmationDialog("Angezeigte Ergänzungen schreiben?", isPresented: $applyConfirm, titleVisibility: .visible) {
            Button("In Wiki übernehmen") { if !locked { knowledge.checkWiki(source, apply: true) } }
        }
    }
}

// The remembered grant is separate from the session-only manual picker. No
// extracted text or search index goes into this file or the cloud chat store.
@MainActor
final class ObsidianKnowledge: ObservableObject {
    struct Source: Identifiable, Codable, Sendable {
        let id: UUID
        var name: String
        var bookmark: Data
    }
    private struct Preferences: Codable {
        var enabled = false
        var subject: String?
        var semantic: Bool?
        var compareResearch: Bool?
        var automaticWiki: Set<UUID>?
        var folders = [Source]()
    }
    private struct Active {
        let folder: DeviceFolder
        let index: ObsidianIndex
    }
    struct Evidence {
        var snippets = [String]()
        var sources = [String]()
        var citations = [VaultCitation]()
        var info = ""
        var incomplete = false
    }

    private static let store = URL.applicationSupportDirectory
        .appendingPathComponent("ObsidianFolders.json", isDirectory: false)
    @Published private var preferences = Preferences()
    @Published private(set) var progress = ""
    @Published private(set) var working = false
    @Published private(set) var issue = ""
    @Published private(set) var proposals = [UUID: WikiPlan]()
    @Published private(set) var wikiStatus = [UUID: String]()
    @Published private(set) var wikiWorking = false
    private var wikiTask: Task<Void, Never>?
    private var checkedAt = [UUID: Date]()

    func automatic(_ source: Source) -> Bool {
        preferences.automaticWiki?.contains(source.id) == true
    }

    func setAutomatic(_ source: Source, _ wants: Bool) {
        guard sources.contains(where: { $0.id == source.id }) else { return }
        var next = preferences
        var ids = next.automaticWiki ?? []
        if wants { ids.insert(source.id) } else { ids.remove(source.id) }
        next.automaticWiki = ids
        do { try persist(next) }
        catch {
            if !wants { preferences = next }
            issue = "Die Wiki-Einstellung konnte nicht dauerhaft gespeichert werden."
        }
    }

    func scheduleWiki(force: Bool = false) {
        guard enabled, !wikiWorking else { return }
        let targets = sources.filter { force || Date().timeIntervalSince(checkedAt[$0.id] ?? .distantPast) >= 60 }
        if !targets.isEmpty { performWiki(targets, automatic: true) }
    }
    func checkWiki(_ source: Source, automatic: Bool = false, apply: Bool = false) {
        performWiki([source], automatic: automatic, apply: apply)
    }
    private func performWiki(_ sources: [Source], automatic: Bool, apply: Bool = false) {
        guard enabled, !wikiWorking else { return }
        wikiWorking = true
        let token = revision
        wikiTask = Task {
            defer {
                if token == revision { self.wikiWorking = false; self.wikiTask = nil }
            }
            for source in sources {
                guard !Task.isCancelled, token == revision, self.sources.contains(where: { $0.id == source.id }) else { return }
                let id = source.id
                do {
                    let grant = try self.open(source)
                    let folder = grant.folder
                    let preview = self.proposals[id]
                    let commit = apply || (automatic && self.automatic(source))
                    let job = Task.detached(priority: .utility) { () throws -> (WikiPlan, Int) in
                        var plan: WikiPlan
                        if apply {
                            guard let preview else { throw CocoaError(.fileNoSuchFile) }
                            plan = preview
                        } else { plan = try WikiMaintenance.scan(folder) }
                        try Task.checkCancellation()
                        let count = plan.edits.count
                        if commit && count > 0 {
                            try ObsidianVault(folder: folder).applyWiki(plan)
                            return (try WikiMaintenance.scan(folder), count)
                        }
                        return (plan, 0)
                    }
                    let (result, written) = try await withTaskCancellationHandler(operation: {
                        try await job.value
                    }, onCancel: { job.cancel() })
                    guard !Task.isCancelled, token == revision else { return }
                    self.proposals[id] = result
                    self.wikiStatus[id] = (written > 0 ? "\(written) Dateien ergänzt. " : "") + result.summary
                    self.checkedAt[id] = Date()
                } catch {
                    guard !Task.isCancelled, token == revision else { return }
                    self.proposals[id] = nil
                    self.wikiStatus[id] = "Prüfe Ordnerfreigabe, Speicher und zwischenzeitliche Änderungen. Vor dem Übernehmen erneut prüfen."
                }
            }
        }
    }
    // Retain a bounded set only until the app locks, backgrounds or loses its grant.
    private var previews = [(UUID, String)]()
    func verify(_ citation: VaultCitation, path: String) async throws -> (ObsidianIndex.Located, String?, URL?) {
        let token = revision
        let parts = path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard enabled, parts.count == 2, let source = sources.first(where: { $0.id == citation.vault && $0.name == String(parts[0]) })
        else { throw CocoaError(.fileReadNoPermission) }
        let folder = try open(source).folder
        let relative = String(parts[1])
        let item = try await Task.detached(priority: .userInitiated) {
            try ObsidianIndex.locate(folder: folder, path: relative, signature: citation.signature,
                                      passage: citation.passage, line: citation.line)
        }.value
        guard token == revision, enabled, !Task.isCancelled else { throw CancellationError() }
        let url = sources.filter({ $0.name == source.name }).count == 1
            ? ObsidianVault(folder: folder).openURL(relative, heading: item.heading) : nil
        return (item, previews.first(where: { $0.0 == citation.id })?.1, url)
    }
    private var active = [UUID: Active]()
    private(set) var revision = UUID()
    var sources: [Source] { preferences.folders }
    var enabled: Bool { preferences.enabled && !sources.isEmpty }
    var subject: String { preferences.subject ?? "" }

    var compareResearch: Bool { preferences.compareResearch == true }
    func setCompare(_ enabled: Bool) {
        var next = preferences
        next.compareResearch = enabled
        pause()
        do { try persist(next) }
        catch { issue = "Die Rechercheoption konnte nicht gespeichert werden." }
    }

    func sourceURL(_ path: String) -> URL? {
        let parts = path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard enabled, parts.count == 2, !parts[0].isEmpty else { return nil }
        let matches = sources.filter { $0.name == String(parts[0]) }
        guard matches.count == 1, let source = matches.first, let grant = try? open(source) else { return nil }
        return ObsidianVault(folder: grant.folder).openURL(String(parts[1]))
    }

    var semantic: Bool { preferences.semantic ?? true }
    func setSemantic(_ enabled: Bool) {
        var next = preferences
        next.semantic = enabled
        pause()
        do { try persist(next) }
        catch { issue = "Die Suchoption konnte nicht gespeichert werden." }
    }

    func setSubject(_ name: String) {
        var next = preferences
        next.subject = String(name.prefix(80))
        do { try persist(next) }
        catch { issue = "Der Name konnte nicht gespeichert werden." }
    }

    init() {
        let url = Self.store
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: url)) }
        catch { issue = "Die gespeicherten Ordnerfreigaben sind nicht lesbar. Wähle den Vault erneut." }
    }

    private func persist(_ next: Preferences) throws {
        let file = Self.store
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if next.folders.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        } else {
            var url = file
            try JSONEncoder().encode(next).write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        preferences = next
        issue = ""
    }

    func pause() {
        wikiTask?.cancel()
        wikiWorking = false
        wikiTask = nil
        checkedAt.removeAll()
        proposals.removeAll()
        previews.removeAll()
        wikiStatus.removeAll()
        revision = UUID()
        working = false
        progress = ""
        for grant in active.values {
            grant.folder.root.stopAccessingSecurityScopedResource()
            Task { await grant.index.clear() }
        }
        active.removeAll()
    }

    func setEnabled(_ enabled: Bool) {
        var next = preferences
        next.enabled = enabled
        pause()
        do { try persist(next) }
        catch {
            if !enabled { preferences = next }
            issue = "Änderung konnte nicht dauerhaft gespeichert werden. Prüfe den freien Speicher."
        }
    }

    func forget(_ id: UUID) {
        var next = preferences
        next.folders.removeAll { $0.id == id }
        next.automaticWiki?.remove(id)
        if next.folders.isEmpty { next.enabled = false; next.subject = nil }
        pause()
        do { try persist(next) }
        catch {
            preferences = next
            issue = "Die Freigabe wurde nur für diese Sitzung entfernt. Prüfe den Speicher."
        }
    }

    func add(_ url: URL) throws {
        guard url.isFileURL, url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        defer { url.stopAccessingSecurityScopedResource() }
        _ = try DeviceFolder(root: url).checked([], directory: true)
        let data = try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        var next = preferences
        next.folders.removeAll { source in
            var stale = false
            let previous = try? URL(resolvingBookmarkData: source.bookmark, options: [],
                                    relativeTo: nil, bookmarkDataIsStale: &stale)
            return previous?.standardizedFileURL.path == url.standardizedFileURL.path
        }
        next.folders.append(Source(id: UUID(), name: url.lastPathComponent, bookmark: data))
        next.enabled = true
        try persist(next)
        pause()
    }

    private func open(_ source: Source) throws -> Active {
        if let grant = active[source.id] { return grant }
        var stale = false
        let root = try URL(resolvingBookmarkData: source.bookmark, options: [],
                           relativeTo: nil, bookmarkDataIsStale: &stale)
        guard root.isFileURL, root.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        let grant = Active(folder: DeviceFolder(root: root), index: ObsidianIndex())
        do {
            _ = try grant.folder.checked([], directory: true)
            if stale || source.name != root.lastPathComponent {
                var next = preferences
                if let i = next.folders.firstIndex(where: { $0.id == source.id }) {
                    next.folders[i].bookmark = try root.bookmarkData(options: [.minimalBookmark],
                        includingResourceValuesForKeys: nil, relativeTo: nil)
                    next.folders[i].name = root.lastPathComponent
                    try persist(next)
                }
            }
            active[source.id] = grant
            return grant
        } catch {
            root.stopAccessingSecurityScopedResource()
            throw error
        }
    }

    func dashboard(_ source: Source) throws -> NotebookFiles {
        guard let current = sources.first(where: { $0.id == source.id }) else { throw CocoaError(.fileReadNoPermission) }
        return try NotebookFiles(folder: open(current).folder, scope: current.id)
    }

    func manual(_ source: Source, access: DeviceAccess) throws {
        guard sources.contains(where: { $0.id == source.id }), access.mode != .off else {
            throw CocoaError(.fileReadNoPermission)
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: source.bookmark, options: [],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        try access.connect(url, asVault: true)
    }

    func find(_ query: String, budget: Int) async throws -> Evidence {
        let token = revision
        while working {
            try await Task.sleep(for: .milliseconds(80))
            guard token == revision else { throw CancellationError() }
        }
        guard enabled else { throw CancellationError() }
        let personal = query.range(of: #"(?i)\b(?:[üu]ber mich|wer bin ich|mein profil|meine person|who am i|about me)\b"#,
                                   options: .regularExpression) != nil
        let words = personal && !subject.isEmpty ? subject + " " + query : query
        var notes = 0, skipped = 0, failed = 0
        var batches = [[(String, UUID, ObsidianIndex.Hit)]]()
        var meaning = 0, vectors = false
        working = true
        defer { if token == revision { working = false } }
        for source in sources {
            try Task.checkCancellation()
            guard token == revision else { throw CancellationError() }
            progress = "Durchsuche „\(source.name)“ …"
            do {
                let grant = try open(source)
                let result = try await grant.index.search(folder: grant.folder, query: words, budget: budget, semantic: semantic)
                guard token == revision else { throw CancellationError() }
                notes += result.count
                skipped += result.skipped
                vectors = vectors || result.vectors
                batches.append(result.hits.map { (grant.folder.root.lastPathComponent + "/" + $0.path, source.id, $0) })
            } catch is CancellationError { throw CancellationError() }
            catch {
                if let grant = active.removeValue(forKey: source.id) {
                    grant.folder.root.stopAccessingSecurityScopedResource()
                    await grant.index.clear()
                }
                failed += 1
            }
        }
        try Task.checkCancellation()
        guard token == revision else { throw CancellationError() }
        var evidence = Evidence()
        var remaining = budget
        var seen = Set<String>()
        func quoted(_ text: String) -> String {
            text.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
                .replacingOccurrences(of: "\u{0}", with: "")
        }
        // Give each connected vault a turn, even if the first returned many hits.
        for n in 0..<(batches.map(\.count).max() ?? 0) {
            for batch in batches where n < batch.count {
                guard remaining > 120, evidence.sources.count < 5 else { break }
                let (path, vault, hit) = batch[n]
                let body = hit.text
                guard seen.insert(body).inserted else { continue }
                let name = String(quoted(path).suffix(200))
                let reserve = max(1, min(5, batches.filter { !$0.isEmpty }.count))
                let size = n == 0 ? min(remaining, max(240, budget / reserve)) : remaining
                let value = String(quoted(body).prefix(max(0, size - name.count - 18)))
                guard !value.isEmpty else { continue }
                evidence.sources.append(path)
                let mark = VaultCitation(id: UUID(), vault: vault, line: hit.line, signature: hit.signature,
                                         passage: hit.passage, semantic: hit.semantic)
                evidence.citations.append(mark)
                previews.append((mark.id, value))
                if previews.count > 60 { previews.removeFirst() }
                if hit.semantic { meaning += 1 }
                let item = "[N\(evidence.sources.count)] \(name)\n\(value)"
                evidence.snippets.append(item)
                remaining -= item.count + 2
            }
        }
        evidence.info = "\(notes) Dateien geprüft · \(evidence.sources.count) Treffer verwendet"
        if semantic { evidence.info += vectors ? " · Semantik aktiv (\(meaning) ohne Worttreffer)" : " · Nur Wortsuche verfügbar" }
        if skipped > 0 { evidence.info += " · \(skipped) übersprungen" }
        if failed > 0 { evidence.info += " · \(failed) Vault(s) nicht erreichbar. Ordner erneut auswählen." }
        evidence.incomplete = failed + skipped > 0
        progress = evidence.info
        scheduleWiki()
        return evidence
    }
}
