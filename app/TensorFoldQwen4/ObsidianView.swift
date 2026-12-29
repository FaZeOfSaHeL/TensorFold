import SwiftUI
import UniformTypeIdentifiers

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
                    TextField("Dein Name im Wiki (optional)", text: Binding(
                        get: { knowledge.subject }, set: { knowledge.setSubject($0) }
                    )).autocorrectionDisabled().disabled(engine.isGenerating || knowledge.working)
                    Text("So findet „Was weißt du über mich?“ auch deine persönliche Seite.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(knowledge.sources) { source in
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
                    Button("Bestand prüfen") {
                        Task { _ = try? await knowledge.find("", budget: 0) }
                    }.disabled(engine.isGenerating || knowledge.working || saving)
                }
            } header: {
                Label("Automatisches Wissen", systemImage: "diamond.fill").foregroundStyle(.purple)
            } footer: {
                Text("Hinzufügen merkt sich den Ordner auch nach einem Neustart. Bei lokalen Fragen sucht TensorFold in Markdown und in TXT unter Raw. Nur passende Auszüge gehen ans lokale Modell. Antworten können daraus zitieren. Temporäre Chats, PC-Modus und Webrecherchen bleiben ausgenommen. Entfernen löscht nur die Freigabe.")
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
        var folders = [Source]()
    }
    private struct Active {
        let folder: DeviceFolder
        let index: ObsidianIndex
    }
    struct Evidence {
        var snippets = [String]()
        var sources = [String]()
        var info = ""
        var incomplete = false
    }

    private static let store = URL.applicationSupportDirectory
        .appendingPathComponent("ObsidianFolders.json", isDirectory: false)
    @Published private var preferences = Preferences()
    @Published private(set) var progress = ""
    @Published private(set) var working = false
    @Published private(set) var issue = ""
    private var active = [UUID: Active]()
    private(set) var revision = UUID()
    var sources: [Source] { preferences.folders }
    var enabled: Bool { preferences.enabled && !sources.isEmpty }
    var subject: String { preferences.subject ?? "" }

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
        var batches = [[(String, String)]]()
        working = true
        defer { if token == revision { working = false } }
        for source in sources {
            try Task.checkCancellation()
            guard token == revision else { throw CancellationError() }
            progress = "Durchsuche „\(source.name)“ …"
            do {
                let grant = try open(source)
                let result = try await grant.index.search(folder: grant.folder, query: words, budget: budget)
                guard token == revision else { throw CancellationError() }
                notes += result.count
                skipped += result.skipped
                batches.append(result.hits.map { (grant.folder.root.lastPathComponent + "/" + $0.path, $0.text) })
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
                let (path, body) = batch[n]
                guard seen.insert(body).inserted else { continue }
                let name = String(quoted(path).suffix(200))
                let reserve = max(1, min(5, batches.filter { !$0.isEmpty }.count))
                let size = n == 0 ? min(remaining, max(240, budget / reserve)) : remaining
                let value = String(quoted(body).prefix(max(0, size - name.count - 18)))
                guard !value.isEmpty else { continue }
                evidence.sources.append(path)
                let item = "[N\(evidence.sources.count)] \(name)\n\(value)"
                evidence.snippets.append(item)
                remaining -= item.count + 2
            }
        }
        evidence.info = "\(notes) Dateien geprüft · \(evidence.sources.count) Treffer verwendet"
        if skipped > 0 { evidence.info += " · \(skipped) übersprungen" }
        if failed > 0 { evidence.info += " · \(failed) Vault(s) nicht erreichbar. Ordner erneut auswählen." }
        evidence.incomplete = failed + skipped > 0
        progress = evidence.info
        return evidence
    }
}
