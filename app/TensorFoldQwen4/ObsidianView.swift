import SwiftUI
import UniformTypeIdentifiers

struct ObsidianView: View {
    @EnvironmentObject private var engine: EngineManager
    var reply: String? = nil

    var body: some View {
        ObsidianPanel(access: engine.deviceAccess, reply: reply)
    }
}

private struct ObsidianPanel: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject var access: DeviceAccess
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
            do { try access.connect(result.get(), asVault: true) }
            catch let error as CocoaError where error.code == .userCancelled { }
            catch { warning = "Ordner nicht verfügbar. Wähle den Ordner deines Vaults in der Dateien-App." }
        }
        .interactiveDismissDisabled(saving)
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
            Text("Obsidian-Vault")
        } footer: {
            Text(access.vault == nil
                ? "Wähle den Hauptordner deines Vaults in „Dateien“. TensorFold zeigt Markdown-Dateien an. Erst deine Auswahl fügt Text in den Chat ein."
                : "Die Ordnerfreigabe endet im Hintergrund. Obsidian kann Notizen je nach deinen Einstellungen synchronisieren.")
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
