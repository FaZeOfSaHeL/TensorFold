import SwiftUI

struct GitHubFileEditor: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    let document: GitHubDocument
    let onCommit: (String) -> Void
    @State private var path: String
    @State private var text: String
    @State private var message = ""
    @State private var preview: GitHubDifference?
    @State private var askToCommit = false
    @State private var discard = false
    @State private var status = ""
    @State private var busy = false

    init(document: GitHubDocument, onCommit: @escaping (String) -> Void) {
        self.document = document
        self.onCommit = onCommit
        _path = State(initialValue: document.path)
        _text = State(initialValue: document.original ?? "")
    }

    private var edit: GitHubEdit {
        GitHubEdit(path: path, sha: document.sha, original: document.original,
                   text: text, message: message.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var changed: Bool {
        !message.isEmpty || path != document.path || !text.utf8.elementsEqual((document.original ?? "").utf8)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(document.repo.full_name).font(.headline)
                    Label(document.head.name, systemImage: "arrow.triangle.branch")
                    if document.original == nil && preview == nil {
                        TextField("Pfad, z. B. docs/Notizen.md", text: $path)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                    } else { Text(verbatim: path).font(.caption.monospaced()).textSelection(.enabled) }
                }
                if !status.isEmpty { Text(status).font(.callout).textSelection(.enabled) }
                if busy { ProgressView("Stand prüfen und Änderung speichern …") }
                if let preview { review(preview) }
                else { content }
            }
            .disabled(busy)
            .navigationTitle(preview != nil ? "Änderung prüfen" : document.writable ? "Datei bearbeiten" : "Datei lesen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(preview != nil ? "Zurück" : "Schließen") {
                        if preview != nil { preview = nil; status = "" }
                        else if changed { discard = true }
                        else { dismiss() }
                    }.disabled(busy)
                }
                if document.writable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(preview == nil ? "Prüfen" : "Commit …") {
                            if preview != nil { askToCommit = true }
                            else {
                                do {
                                    try edit.check()
                                    status = ""
                                    preview = GitHubDifference(old: document.original, new: text)
                                } catch { status = error.localizedDescription }
                            }
                        }.disabled(busy)
                    }
                }
            }
            .alert("Änderungen verwerfen?", isPresented: $discard) {
                Button("Verwerfen", role: .destructive) { dismiss() }
                Button("Weiter bearbeiten", role: .cancel) {}
            }
            .alert(document.repo.isPrivate ? "Commit auf GitHub erstellen?" : "Commit öffentlich veröffentlichen?", isPresented: $askToCommit) {
                Button("Commit erstellen") { commit(edit) }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("\(document.repo.full_name)\n\(document.head.name) · \(path)\n\n„\(edit.message)“\n\nGitHub Actions können automatisch starten.")
            }
        }
        .interactiveDismissDisabled(changed || busy)
    }

    @ViewBuilder private var content: some View {
        Section {
            if document.writable {
                TextEditor(text: $text)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 300).accessibilityLabel("Dateiinhalt")
            } else {
                Text(verbatim: text.isEmpty ? "Leere Datei" : text)
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            }
        } header: {
            Text("UTF-8 · \(text.utf8.count) von 120.000 Byte")
        } footer: {
            if !document.writable { Text("Um zu schreiben, öffne das Repository mit Token und wähle einen Arbeitsbranch.") }
        }
        if document.writable {
            Section {
                TextField("Was änderst du?", text: $message, axis: .vertical)
            } header: {
                Text("Commit-Nachricht")
            } footer: {
                Text("Vor dem Senden siehst du eine Vorschau. Ungesicherte Änderungen bleiben nur in diesem Editor.")
            }
        }
        Section {
            Button {
                guard engine.isUnlocked, engine.composerDocument == nil else { return }
                let filename = path.components(separatedBy: "/").last ?? ""
                engine.composerDocument = AttachedDocument(filename: filename.isEmpty ? "GitHub.txt" : filename,
                                                           text: text, pageCount: nil, wasTruncated: false)
                status = "Die Textdatei hängt am aktuellen Chatentwurf."
            } label: { Label("An Chatentwurf anhängen", systemImage: "paperclip") }
            .disabled(engine.composerDocument != nil || text.isEmpty || text.utf8.count > GitHubEdit.limit)
        } footer: {
            Text(engine.composerDocument == nil
                 ? "Es wird nichts gesendet. Prüfe vor dem Abschicken, ob der Text vertrauliche Daten enthält."
                 : "Der Chatentwurf enthält bereits einen Anhang.")
        }
    }

    @ViewBuilder private func review(_ delta: GitHubDifference) -> some View {
        Section {
            LabeledContent("Sichtbarkeit", value: document.repo.isPrivate ? "Privat" : "Öffentlich")
            LabeledContent("Ausgangsstand", value: String(document.head.commit.sha.prefix(9)))
            Text(verbatim: edit.message).textSelection(.enabled)
        } header: {
            Text(document.original == nil ? "Datei erstellen" : "Datei aktualisieren")
        } footer: {
            Text("Prüfe, ob die Datei Passwörter oder andere vertrauliche Informationen enthält. Der Commit bleibt im Git-Verlauf.")
            if path.hasPrefix(".github/workflows/") {
                Text("Diese Datei bestimmt, welche Aktionen GitHub ausführt. Zum Ändern brauchst du zusätzlich Workflows mit Schreibzugriff.")
            }
        }
        Section {
            if delta.removals > 0 {
                Text(verbatim: delta.removed).foregroundStyle(.red)
                    .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            }
            if delta.additions > 0 {
                Text(verbatim: delta.inserted).foregroundStyle(.green)
                    .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            }
            if text.isEmpty { Text("Die resultierende Datei ist leer.") }
        } header: {
            Text("Ersetzter Bereich ab Zeile \(delta.firstLine)")
        } footer: {
            Text("− zeigt den vorherigen Block, + den neuen. Dazwischen können unveränderte Zeilen liegen. Ein Wagenrücklauf erscheint als ␍.")
        }
    }

    private func commit(_ plan: GitHubEdit) {
        guard !busy, engine.isUnlocked else { return }
        busy = true
        status = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                let api = try document.selection.client()
                let result = try await api.commit(plan, at: document.head, in: document.repo)
                onCommit(result)
                dismiss()
            } catch { status = error.localizedDescription }
        }
    }
}
