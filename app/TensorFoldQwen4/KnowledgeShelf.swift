import SwiftUI
import UIKit

private struct ShelfItem: Codable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let filename: String?
    let project: String?
    let text: String
    let created: Date

    var label: String {
        var fields = [title]
        if let filename, filename != title { fields.append(filename) }
        if let project { fields.append(project) }
        return fields.joined(separator: " · ")
    }
}

private struct ShelfHit: Identifiable, Sendable {
    let item: ShelfItem
    let excerpt: String
    let score: Int
    var id: UUID { item.id }

    static func find(_ items: [ShelfItem], query: String, project: String?, semantic: Bool) -> [ShelfHit] {
        let terms = query.prefix(180).split(whereSeparator: { $0.isWhitespace }).prefix(10).map(String.init)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let model = semantic && !terms.isEmpty ? SemanticMemory.shared : nil
        let question = model?.embed(query)
        let synonyms = question == nil ? [:] : SemanticMemory.alternatives(query)
        return items.compactMap { item -> ShelfHit? in
            guard !Task.isCancelled, project == nil || project == (item.project ?? "") else { return nil }
            var score = 0
            var focus: String.Index?
            for term in terms {
                let inTitle = item.label.range(of: term, options: options) != nil
                let match = item.text.range(of: term, options: options)
                if !inTitle && match == nil { continue }
                score += inTitle ? 2 : 1
                if focus == nil { focus = match?.lowerBound }
            }
            if let question, let model {
                let body = item.title + " " + String(item.text.prefix(4096))
                let match = SemanticMemory.score(SemanticMemory.cosine(question, model.embed(body)), alternatives: synonyms, text: body)
                if match >= SemanticMemory.minimum { score += Int(match * 5) }
            }
            guard terms.isEmpty || score > 0 else { return nil }
            let start = item.text.index(focus ?? item.text.startIndex, offsetBy: -180,
                                        limitedBy: item.text.startIndex) ?? item.text.startIndex
            let end = item.text.index(start, offsetBy: 850, limitedBy: item.text.endIndex) ?? item.text.endIndex
            let left = start == item.text.startIndex ? "" : "…"
            let right = end == item.text.endIndex ? "" : "…"
            return ShelfHit(item: item, excerpt: left + String(item.text[start..<end]) + right, score: score)
        }.sorted { $0.score == $1.score ? $0.item.created > $1.item.created : $0.score > $1.score }
    }
}

/// This store is intentionally independent of chat backups, sync and prompt construction.
private enum ShelfStore {
    static let maxCharacters = 6_000
    static let maxItems = 250
    static let maxBytes = 8 * 1024 * 1024

    static func file() throws -> URL {
        let fm = FileManager.default
        let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                              appropriateFor: nil, create: true)
        var directory = base.appendingPathComponent("Wissensablage", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        return directory.appendingPathComponent("Eintraege.json")
    }

    static func read() throws -> [ShelfItem] {
        let url = try file()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let items = try JSONDecoder().decode([ShelfItem].self, from: Data(contentsOf: url))
        guard items.count <= maxItems, Set(items.map(\.id)).count == items.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return items
    }

    static func change(_ edit: (inout [ShelfItem]) -> Void) throws -> [ShelfItem] {
        // Read again before committing, also when a second app window is open.
        var items = try read()
        edit(&items)
        let encoded = try JSONEncoder().encode(items)
        guard items.count <= maxItems, encoded.count <= maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try encoded.write(to: file(), options: [.atomic, .completeFileProtection])
        return items
    }
}

private struct ShelfCapture: Identifiable {
    let id = UUID()
    let document: AttachedDocument?
    let project: String
    let threadID: UUID
}

/// Read-only native selection prevents silently copying a whole document into the shelf.
private struct ExcerptSelection: UIViewRepresentable {
    let text: String
    @Binding var excerpt: String

    final class Coordinator: NSObject, UITextViewDelegate {
        var selected: Binding<String>
        init(_ selected: Binding<String>) { self.selected = selected }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let text = textView.text, let range = Range(textView.selectedRange, in: text) else {
                selected.wrappedValue = ""
                return
            }
            selected.wrappedValue = String(text[range])
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($excerpt) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isFindInteractionEnabled = true
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.text = text
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ uiView: UITextView, context: Context) {}
}

private struct ShelfEditor: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    let capture: ShelfCapture
    let save: (ShelfItem) throws -> Void
    @State private var title = ""
    @State private var project = ""
    @State private var text = ""
    @State private var errorText = ""

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var allowed: Bool {
        engine.isUnlocked && !engine.isTemporary && engine.activeThreadId == capture.threadID &&
        !clean.isEmpty && clean.count <= ShelfStore.maxCharacters && title.count <= 160 && project.count <= 100
    }

    private func persist() {
        guard allowed else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = project.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = capture.document?.filename ?? String(clean.prefix(48)).replacingOccurrences(of: "\n", with: " ")
        let item = ShelfItem(id: UUID(), title: name.isEmpty ? fallback : name,
                             filename: capture.document?.filename, project: folder.isEmpty ? nil : folder,
                             text: clean, created: Date())
        do {
            try save(item)
            dismiss()
        } catch { errorText = "Speichern fehlgeschlagen. Prüfe freien Speicher und die Grenze von 250 Einträgen oder 8 MiB." }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Titel (optional)", text: $title)
                    TextField("Projekt (optional)", text: $project)
                    if title.count > 160 || project.count > 100 {
                        Text("Titel höchstens 160, Projekt höchstens 100 Zeichen.").font(.caption)
                    }
                }
                if let doc = capture.document {
                    Section {
                        ExcerptSelection(text: doc.text, excerpt: $text).frame(height: 275)
                    } header: {
                        Text(doc.filename).textCase(nil)
                    } footer: {
                        Text("Markiere den gewünschten Text durch langes Drücken. Gespeichert werden nur deine Auswahl, der Dateiname und deine Angaben.")
                    }
                } else {
                    Section("Notiz einfügen oder schreiben") {
                        TextEditor(text: $text).frame(minHeight: 180)
                    }
                }
                Section {
                    Text("\(clean.count) von 6.000 Zeichen").monospacedDigit()
                        .foregroundStyle(clean.count > ShelfStore.maxCharacters ? Color.red : Color.secondary)
                    if capture.document != nil && !clean.isEmpty { Text(clean).lineLimit(5).font(.footnote) }
                    if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
                } footer: {
                    Text("Nur auf diesem Gerät. Die Wissensablage ist unabhängig von der Speicherung im Chat.")
                }
            }
            .navigationTitle(capture.document == nil ? "Neue Notiz" : "Auszug sichern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Speichern") { persist() }.disabled(!allowed) }
            }
            .onAppear { project = capture.project }
        }
    }
}

struct KnowledgeShelfView: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @State private var items: [ShelfItem] = []
    @State private var hits: [ShelfHit] = []
    @State private var query: String

    init(initialQuery: String = "") {
        _query = State(initialValue: String(initialQuery.prefix(180)))
    }
    @State private var project: String?
    @State private var capture: ShelfCapture?
    @State private var removing: ShelfItem?
    @State private var notice = ""
    @State private var selection = Set<UUID>()
    @State private var revision = UUID()

    private struct Search: Equatable {
        let query: String
        let project: String?
        let revision: UUID
    }

    private var canAttach: Bool {
        engine.isUnlocked && !engine.isGenerating && !engine.isTemporary &&
        engine.composerImage == nil && engine.composerDocument == nil
    }

    private func display(_ list: [ShelfItem]) {
        items = list
        if let project, !project.isEmpty && !list.contains(where: { $0.project == project }) {
            self.project = nil
        }
        notice = ""
        revision = UUID()
    }

    private func attach() {
        guard canAttach else { return }
        let chosen = hits.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let text = chosen.enumerated().map { index, hit in
            "[\(index + 1)] \(hit.item.label)\n\(hit.excerpt)"
        }.joined(separator: "\n\n")
        engine.composerDocument = AttachedDocument(filename: "Wissensablage · \(chosen.count) Auszüge.txt",
                                                    text: text, pageCount: nil,
                                                    wasTruncated: chosen.contains { $0.item.text != $0.excerpt })
        engine.selectedTab = 2
        dismiss()
    }

    private func row(_ hit: ShelfHit) -> some View {
        let checked = selection.contains(hit.id)
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                if checked { selection.remove(hit.id) }
                else if selection.count < 6 { selection.insert(hit.id) }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                    Text(hit.item.title).font(.headline).foregroundStyle(.primary)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .disabled(!checked && selection.count >= 6)
            if let filename = hit.item.filename {
                Label(filename, systemImage: "doc.text").font(.caption).foregroundStyle(.secondary)
            }
            if let name = hit.item.project {
                Label(name, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
            }
            Text(hit.excerpt).font(.subheadline).textSelection(.enabled)
            if hit.excerpt != hit.item.text {
                DisclosureGroup("Vollständiger Eintrag") {
                    Text(hit.item.text).font(.subheadline).textSelection(.enabled)
                }.font(.caption)
            }
            HStack {
                Text(hit.item.created, style: .date).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Löschen", role: .destructive) { removing = hit.item }.buttonStyle(.borderless).font(.caption)
            }
        }.padding(.vertical, 6)
    }

    private var library: some View {
        List {
            Section {
                Button {
                    capture = ShelfCapture(document: nil, project: project ?? engine.activeProject ?? "",
                                           threadID: engine.activeThreadId)
                } label: { Label("Notiz hinzufügen", systemImage: "square.and.pencil") }
                if let document = engine.composerDocument {
                    Button {
                        capture = ShelfCapture(document: document, project: project ?? engine.activeProject ?? "",
                                               threadID: engine.activeThreadId)
                    } label: { Label("Auszug aus „\(document.filename)“ sichern", systemImage: "text.quote") }
                }
            } footer: {
                Text("Nur lokal auf diesem Gerät. Hänge im Chat ein Dokument an, um daraus Text auszuwählen. Weder automatische Erfassung noch Cloud-Abgleich. Beim späteren Senden erhält das gewählte Modell die angehängten Auszüge.")
            }
            Section {
                Picker("Projekt", selection: $project) {
                    Text("Alle Projekte").tag(String?.none)
                    Text("Ohne Projekt").tag(String?.some(""))
                    ForEach(Set(items.compactMap(\.project)).sorted(), id: \.self) { name in
                        Text(name).tag(String?.some(name))
                    }
                }
                if !notice.isEmpty { Text(notice).foregroundStyle(.red) }
            }
            Section {
                if hits.isEmpty {
                    Text(items.isEmpty ? "Noch keine Einträge" : "Keine Treffer").foregroundStyle(.secondary)
                }
                ForEach(hits) { hit in row(hit) }
            } header: { Text("\(hits.count) Treffer") }
        }
        .searchable(text: $query, prompt: "Wörter, Titel oder Dateiname")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 5) {
                if engine.composerDocument != nil || engine.composerImage != nil {
                    Text("Im Chat liegt bereits ein Anhang. Er bleibt erhalten. Entferne ihn dort, um Auszüge anzuhängen.").font(.caption)
                }
                Button("Sichtbare Auszüge anhängen (\(selection.count)/6)") { attach() }
                    .buttonStyle(.borderedProminent).disabled(!canAttach || selection.isEmpty)
            }.padding(12).frame(maxWidth: .infinity).background(.regularMaterial)
        }
        .onAppear {
            do { display(try ShelfStore.read()) }
            catch { notice = "Wissensablage nicht lesbar. Vorhandene Daten bleiben erhalten." }
        }
        .task(id: Search(query: query, project: project, revision: revision)) {
            selection.removeAll()
            let input = items, words = query, filter = project, similarity = engine.preferences.useSimilarity != false
            if !words.isEmpty { try? await Task.sleep(nanoseconds: 160_000_000) }
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                ShelfHit.find(input, query: words, project: filter, semantic: similarity)
            }.value
            guard !Task.isCancelled else { return }
            hits = result
        }
        .sheet(item: $capture) { source in
            ShelfEditor(capture: source) { item in
                guard !engine.isTemporary, engine.isUnlocked else { throw CocoaError(.userCancelled) }
                display(try ShelfStore.change { $0.insert(item, at: 0) })
                query = ""
                project = item.project
            }
        }
        .alert(item: $removing) { item in
            Alert(title: Text("Eintrag löschen?"),
                  message: Text("„\(item.title)“ wird aus der Wissensablage entfernt. In Chats verwendete Auszüge bleiben bestehen."),
                  primaryButton: .destructive(Text("Löschen")) {
                    guard !engine.isTemporary && engine.isUnlocked else { return }
                    do { display(try ShelfStore.change { $0.removeAll { $0.id == item.id } }) }
                    catch { notice = "Der Eintrag konnte nicht gelöscht werden." }
                  }, secondaryButton: .cancel(Text("Abbrechen")))
        }
    }

    var body: some View {
        Group {
            if engine.isTemporary || !engine.isUnlocked {
                ContentUnavailableView("Wissensablage pausiert", systemImage: "lock",
                                       description: Text("Öffne einen normalen Chat in der entsperrten App."))
            } else {
                library
            }
        }
        .navigationTitle("Wissensablage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
        }
    }
}
