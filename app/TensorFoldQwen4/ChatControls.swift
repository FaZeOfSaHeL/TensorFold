import SwiftUI

struct ThreadLibraryView: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @State private var shelf: Shelf = .active
    @State private var search = ""
    @State private var project = ""
    @State private var editTarget: ChatThread?
    @State private var field = ""
    @State private var editsProject = false
    @State private var editing = false

    private enum Shelf: String, CaseIterable {
        case active = "Chats", archive = "Archiv", trash = "Papierkorb"
    }

    private var projects: [String] {
        Set(engine.allThreads.compactMap(\.project)).sorted()
    }

    private var rows: [ChatThread] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return engine.allThreads.filter { thread in
            switch shelf {
            case .active: guard thread.isActive else { return false }
            case .archive: guard thread.archived == true && thread.trashedAt == nil else { return false }
            case .trash: guard thread.trashedAt != nil else { return false }
            }
            if !project.isEmpty && project != thread.project { return false }
            if query.isEmpty { return true }
            if thread.title.localizedStandardContains(query) ||
                thread.project?.localizedStandardContains(query) == true ||
                thread.draft?.text.localizedStandardContains(query) == true { return true }
            return thread.messages.contains {
                $0.content.localizedStandardContains(query) || $0.attachmentTitle?.localizedStandardContains(query) == true
            }
        }.sorted(by: ChatThread.sortedForLibrary)
    }

    private func edit(_ thread: ChatThread, project: Bool) {
        editTarget = thread
        editsProject = project
        field = project ? (thread.project ?? "") : thread.title
        editing = true
    }

    @ViewBuilder private func actions(_ thread: ChatThread) -> some View {
        if thread.isActive {
            Button { engine.togglePin(thread) } label: {
                Label(thread.pinned == true ? "Lösen" : "Anheften",
                      systemImage: thread.pinned == true ? "pin.slash" : "pin")
            }
            Button { edit(thread, project: false) } label: { Label("Umbenennen", systemImage: "pencil") }
            Menu {
                ForEach(projects, id: \.self) { name in
                    Button(name) { engine.setProject(name, for: thread) }
                }
                Button("Projekt benennen …") { edit(thread, project: true) }
                if thread.project != nil {
                    Button("Zuordnung entfernen") { engine.setProject(nil, for: thread) }
                }
            } label: { Label("Projekt", systemImage: "folder") }
            Button { engine.archiveThread(thread) } label: { Label("Archivieren", systemImage: "archivebox") }
        } else {
            Button { engine.restoreThread(thread) } label: { Label("Zurück zu Chats", systemImage: "arrow.uturn.backward") }
        }
        if thread.trashedAt == nil {
            Button(role: .destructive) { engine.deleteThread(thread) } label: {
                Label("In den Papierkorb", systemImage: "trash")
            }
        }
    }

    private func row(_ thread: ChatThread) -> some View {
        HStack(spacing: 12) {
            Button {
                if thread.isActive {
                    engine.selectThread(thread)
                    if engine.activeThreadId == thread.id {
                        engine.selectedTab = 2
                        dismiss()
                    }
                } else {
                    engine.restoreThread(thread)
                }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        if thread.pinned == true { Image(systemName: "pin.fill").font(.caption) }
                        Text(thread.title).lineLimit(1).font(.headline)
                        if thread.id == engine.activeThreadId {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        }
                    }
                    if let project = thread.project {
                        Label(project, systemImage: "folder").font(.caption).foregroundStyle(Color.accentColor)
                    }
                    if let draft = thread.draft {
                        Text("Entwurf · " + (draft.text.isEmpty ? "Anhang" : draft.text))
                            .font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                    } else if let last = thread.messages.last {
                        Text(last.content).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(thread.updatedAt, style: .relative)
                        if !thread.isActive {
                            Label("Wiederherstellen", systemImage: "arrow.uturn.backward")
                                .foregroundStyle(Color.accentColor)
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { actions(thread) } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 40, height: 44)
            }
            .accessibilityLabel("Chat verwalten")
            .buttonStyle(.borderless)
        }
        .disabled(engine.isGenerating)
        .padding(.vertical, 4)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Bereich", selection: $shelf) {
                    ForEach(Shelf.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                if !projects.isEmpty || !project.isEmpty {
                    Picker("Projekt", selection: $project) {
                        Text("Alle Projekte").tag("")
                        ForEach(projects, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.menu)
                }
                let items = rows
                if items.isEmpty {
                    ContentUnavailableView(search.isEmpty ? "Keine Chats" : "Keine Treffer",
                                           systemImage: shelf == .trash ? "trash" : "bubble.left.and.bubble.right")
                } else {
                    List(items) { thread in row(thread) }.listStyle(.plain)
                }
            }
            .navigationTitle("Verlauf")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Nachrichten, Titel, Dateien")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        engine.startNewChat()
                        if !engine.hasUnsavedChat {
                            engine.selectedTab = 2
                            dismiss()
                        }
                    } label: { Label("Neuer Chat", systemImage: "square.and.pencil") }
                    .disabled(engine.isGenerating)
                }
            }
            .alert(editsProject ? "Projekt benennen" : "Chat umbenennen", isPresented: $editing) {
                TextField(editsProject ? "Projekt" : "Titel", text: $field)
                Button("Abbrechen", role: .cancel) {}
                Button("Speichern") {
                    guard let thread = editTarget else { return }
                    if editsProject { engine.setProject(field, for: thread) }
                    else { engine.renameThread(thread, title: field) }
                }.disabled(field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

struct MessageActionsView: View {
    @EnvironmentObject private var engine: EngineManager
    let message: ChatMessage
    @State private var editing = false
    @State private var text = ""
    @State private var failed = false

    var body: some View {
        if message.role == "user" && !engine.isTemporary {
            Button {
                text = message.content
                editing = true
            } label: {
                Label("Bearbeiten", systemImage: "pencil").font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(engine.isGenerating)
            .sheet(isPresented: $editing) {
                NavigationStack {
                    Form {
                        Section {
                            TextEditor(text: $text).frame(minHeight: 140)
                        } footer: {
                            Text("Du öffnest einen neuen Chat mit den vorherigen Nachrichten. Deine Änderung ist dort ein Entwurf. Das Original bleibt erhalten.")
                        }
                        if engine.hasPendingDraft {
                            Text("Im Eingabefeld liegt noch ein Entwurf. Schließe ihn ab, bevor du eine Abzweigung erstellst.")
                        }
                        if failed { Text("Der neue Chat konnte nicht gespeichert werden. Prüfe den freien Speicherplatz.") }
                    }
                    .navigationTitle("Nachricht bearbeiten")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { editing = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Abzweigen") {
                                do {
                                    try engine.branchForEditing(message, text: text)
                                    editing = false
                                } catch { failed = true }
                            }.disabled(engine.hasPendingDraft || engine.isGenerating ||
                                       text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        } else if let versions = message.versions, versions.count > 1 {
            HStack(spacing: 4) {
                Button { engine.chooseReply(message, at: versions.index - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 40)
                }.disabled(versions.index <= 0).accessibilityLabel("Vorherige Antwort")
                Text("\(versions.index + 1) / \(versions.count)").monospacedDigit()
                Button { engine.chooseReply(message, at: versions.index + 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 36, height: 40)
                }.disabled(versions.index >= versions.count - 1).accessibilityLabel("Nächste Antwort")
            }.font(.caption).buttonStyle(.borderless).disabled(engine.isGenerating)
        }
    }
}

struct BackupCenterView: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @State private var snapshots: [ChatStore.Backup] = []
    @State private var notice = ""
    @State private var selected: ChatStore.Backup?

    private func refresh() {
        do { snapshots = try engine.backupList() }
        catch { notice = "Sicherungen nicht lesbar. \(error.localizedDescription)" }
    }

    var body: some View {
        List {
            Section {
                Button {
                    do {
                        let count = try engine.backupChats()
                        notice = "\(count) Chats manuell gesichert."
                        refresh()
                    } catch { notice = "Sicherung fehlgeschlagen. \(error.localizedDescription)" }
                } label: { Label("Alle Chats sichern", systemImage: "tray.and.arrow.down") }
                .disabled(engine.isGenerating)
                if !notice.isEmpty { Text(notice).font(.callout) }
            } footer: {
                Text("Pro Chat bleibt ein früherer Stand automatisch erhalten. Eine manuelle Sicherung ersetzt den vorherigen manuellen Stand. Alles bleibt lokal unter „Chats/Sicherungen“. Fotos verweisen auf „Chats/Images“. Sichere den ganzen Chatordner vor dem Löschen der App.")
            }
            Section("Als neuen Chat öffnen") {
                if snapshots.isEmpty { Text("Noch keine Sicherungen").foregroundStyle(.secondary) }
                ForEach(snapshots) { item in
                    Button { selected = item } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.thread.title).lineLimit(2)
                            Text((item.manual ? "Manuell · " : "Automatisch · ") + item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.disabled(engine.isGenerating)
                }
            }
        }
        .navigationTitle("Chatsicherungen")
        .onAppear { refresh() }
        .alert(item: $selected) { backup in
            Alert(title: Text("Kopie wiederherstellen?"), message: Text(backup.thread.title),
                  primaryButton: .default(Text("Öffnen")) {
                    do { try engine.restoreBackup(backup); dismiss() }
                    catch { notice = "Wiederherstellung fehlgeschlagen. \(error.localizedDescription)" }
                  }, secondaryButton: .cancel(Text("Abbrechen")))
        }
    }
}
