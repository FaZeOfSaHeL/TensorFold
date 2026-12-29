import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

private enum CloudIssue: LocalizedError {
    case folder, key, incomplete, size, blocked

    var errorDescription: String? {
        switch self {
        case .folder: return "Bitte einen zugänglichen übergeordneten Ordner in „Dateien“ wählen."
        case .key: return "Hier besteht bereits eine Verbindung oder der Schlüssel passt nicht. Prüfe Ordner und Schlüssel."
        case .incomplete: return "Dateien fehlen, sind noch nicht geladen oder konnten nicht geprüft werden. Lade den Ordner in „Dateien“ und versuche es erneut."
        case .size: return "Die lokale Grenze für die Synchronisierung wurde erreicht. Bestehende Dateien bleiben erhalten."
        case .blocked: return "Entsperre TensorFold und beende laufende Antworten oder temporäre Chats."
        }
    }
}

private struct CloudPair: Codable {
    var bookmark: Data
    let key: Data
    let folderName: String
    var automatic = false
    var selected = Set<UUID>()
    var cursors = [UUID: UUID]()
    var lastSync: Date?

    /// Keep the key and permission bookmark outside the shared Documents folder.
    static func localURL() throws -> URL {
        let fm = FileManager.default
        let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                              appropriateFor: nil, create: true)
        var folder = base.appendingPathComponent("CloudPair", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        return folder.appendingPathComponent("connection.json")
    }

    func persist() throws {
        try JSONEncoder().encode(self).write(to: Self.localURL(), options: [.atomic, .completeFileProtection])
    }
}

/// One immutable, independently authenticated file per revision. File names
/// contain only random IDs. Never delete or replace another device's changes.
private enum CloudFiles {
    private static let subfolder = "TensorFold-Sync-v1"
    private static let marker = "Verbindung.tfkey"
    private static let header = CloudRecordCodec.header
    private static let maxRecord = 4 * 1024 * 1024
    private static let maxTotal = 64 * 1024 * 1024

    static func pair(parent: URL, code: String) throws -> CloudPair {
        guard parent.isFileURL, parent.lastPathComponent != subfolder,
              parent.startAccessingSecurityScopedResource() else { throw CloudIssue.folder }
        defer { parent.stopAccessingSecurityScopedResource() }
        let bookmark = try parent.bookmarkData(options: [.minimalBookmark],
                                               includingResourceValuesForKeys: nil, relativeTo: nil)
        let key: Data
        if code.isEmpty {
            key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        } else {
            guard let raw = Data(base64Encoded: code), raw.count == 32 else { throw CloudIssue.key }
            key = raw
        }
        let pair = CloudPair(bookmark: bookmark, key: key, folderName: parent.lastPathComponent)
        try coordinate(parent: parent, pair: pair, create: code.isEmpty) { _ in () }
        return pair
    }

    private static func protectedData(_ raw: Data, key: Data) throws -> Data {
        guard raw.count + 28 <= maxRecord else { throw CloudIssue.size }
        return try CloudRecordCodec.seal(raw, key: key)
    }

    private static func open(_ file: URL, key: Data, limit: Int) throws -> Data {
        let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, size > 0, size <= limit else { throw CloudIssue.incomplete }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), data.count == size else { throw CloudIssue.incomplete }
        return try CloudRecordCodec.open(data, key: key)
    }

    /// Coordinate the whole folder off the UI thread, including provider access.
    private static func coordinate<T>(parent: URL, pair: CloudPair, create: Bool,
                                      body: @escaping (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var issue: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(writingItemAt: parent, options: [], error: &issue) { url in
            result = Result {
                try Task.checkCancellation()
                let fm = FileManager.default
                let folder = url.appendingPathComponent(subfolder, isDirectory: true)
                let check = folder.appendingPathComponent(marker)
                if create {
                    guard !fm.fileExists(atPath: folder.path) else { throw CloudIssue.key }
                    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                    let sealed = try protectedData(header, key: pair.key)
                    try sealed.write(to: check, options: .withoutOverwriting)
                }
                let flags = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard flags.isDirectory == true, flags.isSymbolicLink != true else { throw CloudIssue.folder }
                guard (try? open(check, key: pair.key, limit: 128)) == header else { throw CloudIssue.key }
                return try body(folder)
            }
        }
        if let issue { throw issue }
        guard let result else { throw CloudIssue.folder }
        return try result.get()
    }

    struct Exchange {
        var pair: CloudPair
        var revisions: [CloudRevision]
        var byteCount: Int
    }

    static func exchange(_ pair: CloudPair, additions: [CloudRevision] = []) throws -> Exchange {
        var stale = false
        let parent = try URL(resolvingBookmarkData: pair.bookmark, options: [],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        guard parent.startAccessingSecurityScopedResource() else { throw CloudIssue.folder }
        defer { parent.stopAccessingSecurityScopedResource() }
        var current = pair
        if stale {
            current.bookmark = try parent.bookmarkData(options: [.minimalBookmark],
                                                      includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return try coordinate(parent: parent, pair: current, create: false) { folder in
            let entries = try FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
            guard entries.count + additions.count <= 4096 else { throw CloudIssue.size }
            var bytes = 0
            var items: [CloudRevision] = []
            for url in entries {
                try Task.checkCancellation()
                if url.lastPathComponent.hasSuffix(".tfchat.icloud") { throw CloudIssue.incomplete }
                guard url.pathExtension == "tfchat" else { continue }
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size > 0, size <= maxRecord, size <= maxTotal - bytes else { throw CloudIssue.size }
                bytes += size
                // A second pass only rechecks quotas before writing new immutable files.
                guard additions.isEmpty else { continue }
                guard let raw = try? open(url, key: pair.key, limit: maxRecord),
                      let revision = try? JSONDecoder().decode(CloudRevision.self, from: raw),
                      revision.text.valid, revision.id.uuidString + ".tfchat" == url.lastPathComponent
                else { throw CloudIssue.incomplete }
                items.append(revision)
            }
            for addition in additions {
                try Task.checkCancellation()
                let sealed = try protectedData(JSONEncoder().encode(addition), key: pair.key)
                guard sealed.count <= maxTotal - bytes else { throw CloudIssue.size }
                bytes += sealed.count
                let url = folder.appendingPathComponent(addition.id.uuidString + ".tfchat")
                let temp = folder.appendingPathComponent(UUID().uuidString + ".partial")
                try sealed.write(to: temp, options: .withoutOverwriting)
                do {
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at: temp, to: url)
                } catch {
                    try? FileManager.default.removeItem(at: temp)
                    throw error
                }
            }
            return Exchange(pair: current, revisions: items, byteCount: bytes)
        }
    }
}

@MainActor
final class CloudSync: ObservableObject {
    @Published fileprivate private(set) var pair: CloudPair?
    @Published fileprivate private(set) var running = false
    @Published fileprivate var status = ""
    private var pending: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var lastAttempt: Date?
    private var reschedule = false

    init() {
        guard let url = try? CloudPair.localURL(), FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let saved = try JSONDecoder().decode(CloudPair.self, from: Data(contentsOf: url))
            guard saved.key.count == 32 else { throw CloudIssue.key }
            pair = saved
        } catch { status = "Verbindung nicht lesbar. Ordner mit dem bisherigen Schlüssel erneut verknüpfen." }
    }

    private func background<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        let worker = Task.detached(priority: .utility, operation: operation)
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }

    fileprivate func connect(_ url: URL, code: String) {
        guard !running, pair == nil else { return }
        running = true
        work = Task {
            defer { running = false; work = nil }
            do {
                let saved = try await background { try CloudFiles.pair(parent: url, code: code) }
                try saved.persist()
                pair = saved
                status = "Verknüpft. Wähle die Chats aus und starte den Abgleich."
            } catch { status = (error as? CloudIssue)?.localizedDescription ?? "Ordner nicht verfügbar. Freigabe und Netzwerk prüfen." }
        }
    }

    fileprivate func disconnect() {
        guard !running else { return }
        do {
            try FileManager.default.removeItem(at: CloudPair.localURL())
            pause()
            pair = nil
            lastAttempt = nil
            status = "Verbindung getrennt. Die Dateien im ausgewählten Ordner bleiben erhalten."
        } catch { status = "Verbindung konnte nicht entfernt werden." }
    }

    fileprivate func update(engine: EngineManager, _ change: (inout CloudPair) -> Void) {
        guard !running, var updated = pair else { return }
        change(&updated)
        do {
            try updated.persist()
            pair = updated
            pending?.cancel()
            pending = nil
            schedule(engine: engine)
        } catch { status = "Die Änderung konnte nicht gespeichert werden." }
    }

    func pause() {
        reschedule = false
        pending?.cancel()
        pending = nil
        work?.cancel()
    }

    /// Coalesce saves and foreground events. Background execution is not required.
    func schedule(engine: EngineManager) {
        guard pair?.automatic == true, pending == nil else { return }
        if running { reschedule = true; return }
        let elapsed = lastAttempt.map { Date().timeIntervalSince($0) } ?? 60
        let delay = max(3, min(60, 60 - elapsed))
        pending = Task { [weak self, weak engine] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, let engine, !Task.isCancelled else { return }
            self.pending = nil
            guard self.pair?.automatic == true, engine.isUnlocked,
                  UIApplication.shared.applicationState == .active else { return }
            if engine.isTemporary || engine.isGenerating { return }
            self.synchronize(engine: engine)
        }
    }

    private func available(_ engine: EngineManager) -> Bool {
        engine.isUnlocked && !engine.isTemporary && !engine.isGenerating &&
        !engine.hasUnsavedChat && UIApplication.shared.applicationState == .active
    }

    fileprivate func synchronize(engine: EngineManager) {
        guard !running, let saved = pair else { return }
        guard available(engine) else { status = CloudIssue.blocked.localizedDescription; return }
        pending?.cancel()
        pending = nil
        running = true
        lastAttempt = Date()
        work = Task {
            defer {
                running = false
                work = nil
                if reschedule {
                    reschedule = false
                    schedule(engine: engine)
                }
            }
            do {
                let read = try await background { try CloudFiles.exchange(saved) }
                try Task.checkCancellation()
                guard available(engine) else { throw CloudIssue.blocked }
                var next = read.pair
                let grouped = Dictionary(grouping: read.revisions, by: { $0.text.id })
                let ids = Set(grouped.keys).union(saved.selected)
                var uploads: [CloudRevision] = []
                var installed = 0, copies = 0, skipped = 0
                for id in ids {
                    let local = engine.allThreads.first { $0.id == id }
                    if local != nil && !saved.selected.contains(id) { continue }
                    if local?.isActive == false { continue }
                    // The active draft and unretained attachments only exist in memory.
                    if engine.activeThreadId == id && (engine.hasPendingDraft ||
                        engine.messages.contains(where: { $0.document?.keepInHistory == false })) {
                        skipped += 1
                        continue
                    }
                    let plan = CloudPlan.plan(local: local, cursor: saved.cursors[id], versions: grouped[id] ?? [])
                    guard !plan.deferred else { skipped += 1; continue }
                    if let thread = plan.install {
                        try engine.commitCloudThread(thread)
                        installed += 1
                    }
                    for conflict in plan.conflicts {
                        guard !engine.allThreads.contains(where: { $0.id == conflict.id }),
                              let copy = conflict.text.thread(conflictID: conflict.id) else { continue }
                        try engine.commitCloudThread(copy)
                        copies += 1
                    }
                    if let item = plan.upload { uploads.append(item) }
                    else if let checkpoint = plan.checkpoint { next.cursors[id] = checkpoint }
                }
                try next.persist()
                pair = next
                var bytes = read.byteCount
                if !uploads.isEmpty {
                    let additions = uploads
                    let savedState = next
                    let written = try await background { try CloudFiles.exchange(savedState, additions: additions) }
                    next.bookmark = written.pair.bookmark
                    for item in additions { next.cursors[item.text.id] = item.id }
                    bytes = written.byteCount
                }
                next.lastSync = Date()
                try next.persist()
                pair = next
                let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                status = "\(uploads.count) gesendet · \(installed) empfangen · \(copies) Konfliktkopien · \(skipped) zurückgestellt. Ordnerinhalt: \(size)."
            } catch is CancellationError {
                status = "Abgleich unterbrochen. Beim nächsten Mal werden vorhandene Stände geprüft."
            } catch {
                status = (error as? CloudIssue)?.localizedDescription ?? "Abgleich unvollständig. Prüfe die Ordnerfreigabe, freien Speicher und die Verbindung."
            }
        }
    }
}

struct CloudSyncView: View {
    @EnvironmentObject private var engine: EngineManager

    var body: some View {
        CloudFolderSettings(sync: engine.cloudSync)
    }
}

private struct CloudFolderSettings: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.scenePhase) private var phase
    @ObservedObject var sync: CloudSync
    @State private var choosing = false
    @State private var joining = false
    @State private var code = ""
    @State private var reveal = false
    @State private var removing = false

    var body: some View {
        Form {
            Section {
                Label("Über die Dateien-App", systemImage: "icloud")
                Text("Wähle auf beiden Geräten denselben privaten Ordner in iCloud Drive. TensorFold legt darin „TensorFold-Sync-v1“ an. Ein lokaler Ordner bleibt auf dem Gerät. Bei anderen Anbietern gilt deren Freigabe und Synchronisierung.")
                Text("Übertragen werden nur Titel, Projekt und sichtbare Fragen und Antworten freigegebener Chats. Auch in Antworten zitierte Inhalte können vertraulich sein.")
                Text("Fotos, Anhänge, Entwürfe, Denkverlauf, Werkzeugdaten, ältere Antwortversionen und temporäre Chats bleiben lokal. Archiv und Papierkorb pausieren den Abgleich. Löschungen werden nicht übertragen.")
            }
            .font(.subheadline)
            if let pair = sync.pair {
                linked(pair)
            } else {
                setup
            }
            if sync.running || !sync.status.isEmpty {
                Section("Status") {
                    if sync.running { ProgressView("Bitte warten …") }
                    if !sync.status.isEmpty { Text(sync.status).font(.footnote) }
                }
            }
            Section("Aufbewahrung") {
                Text("Jeder neue Stand bleibt als eigene verschlüsselte Datei erhalten. Bei gleichzeitigen Änderungen entsteht eine lokale Konfliktkopie. Das Trennen entfernt nur den Schlüssel und die Berechtigung aus dieser App.")
                Text("Maximal 2 MB Nachrichtentext je Chat und insgesamt 64 MiB verschlüsselte Stände. Bei Bedarf einen neuen Ordner einrichten. Für den Abgleich müssen die Dateien heruntergeladen sein.")
            }.font(.footnote)
        }
        .navigationTitle("Ordnerabgleich")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            let key = joining ? code.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            code = ""
            guard !joining || !key.isEmpty else { return }
            sync.connect(url, code: key)
        }
        .onChange(of: phase) { _, value in
            if value != .active { reveal = false }
            if value == .background { code = "" }
        }
        .onDisappear { reveal = false; code = "" }
        .alert("Verbindung trennen?", isPresented: $removing) {
            Button("Abbrechen", role: .cancel) {}
            Button("Trennen", role: .destructive) { reveal = false; sync.disconnect() }
        } message: {
            Text("Bewahre den Schlüssel vorher sicher auf. Ohne ihn sind die verschlüsselten Stände für eine erneute Einrichtung nicht nutzbar. Lokale Chats und Dateien im Ordner bleiben erhalten.")
        }
    }

    private var setup: some View {
        Section {
            Picker("Einrichtung", selection: $joining) {
                Text("Neu").tag(false)
                Text("Verbinden").tag(true)
            }.pickerStyle(.segmented)
            if joining {
                SecureField("Verbindungsschlüssel", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                Text("Gib den Schlüssel vom ersten Gerät ein. Wähle anschließend den übergeordneten Ordner.")
            } else {
                Text("Beim Einrichten wird nur eine verschlüsselte Kennung geschrieben. Deine Chats wählst du danach einzeln aus.")
            }
            Button(joining ? "Ordner wählen und verbinden" : "Ordner wählen und einrichten") { choosing = true }
                .disabled(sync.running || (joining && code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        } header: {
            Text("Verschlüsselte Verbindung")
        } footer: {
            Text("Schlüssel und Ordnerfreigabe bleiben lokal in dieser Installation. Wer Schlüssel und Zugriff auf den Ordner besitzt, kann die freigegebenen Chats lesen und neue Versionen anlegen.")
        }
    }

    @ViewBuilder private func linked(_ pair: CloudPair) -> some View {
        Section {
            Label(pair.folderName, systemImage: "folder")
            if let date = pair.lastSync {
                Text("Letzter Abgleich · " + date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Automatisch im Vordergrund", isOn: Binding(
                get: { sync.pair?.automatic == true },
                set: { value in sync.update(engine: engine) { $0.automatic = value } }
            ))
            Button("Jetzt abgleichen") { sync.synchronize(engine: engine) }
                .disabled(engine.isTemporary || engine.isGenerating)
        } footer: {
            Text("Beim Öffnen und nach Änderungen, höchstens einmal pro Minute. Neue Chats im Ordner werden einmal importiert. Für weiteren Austausch den Chat auf diesem Gerät freigeben. Änderungen mit offenen Anhängen oder Entwürfen werden zurückgestellt.")
        }.disabled(sync.running)

        Section {
            ForEach(engine.threads.filter { !$0.messages.isEmpty }) { thread in
                Toggle(thread.title, isOn: Binding(
                    get: { sync.pair?.selected.contains(thread.id) == true },
                    set: { enabled in
                        sync.update(engine: engine) { state in
                            if enabled { state.selected.insert(thread.id) }
                            else { state.selected.remove(thread.id) }
                        }
                    }
                )).lineLimit(2)
            }
            if !engine.threads.contains(where: { !$0.messages.isEmpty }) {
                Text("Noch keine gespeicherten Gespräche.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Für beide Richtungen freigeben")
        } footer: {
            Text("Nur vollständig beantwortete Gespräche. Ausschalten beendet den künftigen Austausch für diesen Chat. Frühere Stände bleiben im Ordner.")
        }.disabled(sync.running)

        Section {
            Button(reveal ? "Schlüssel ausblenden" : "Schlüssel anzeigen") { reveal.toggle() }
            if reveal && engine.isUnlocked {
                Text(pair.key.base64EncodedString()).font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled).privacySensitive()
            }
            Button("Verbindung trennen", role: .destructive) { removing = true }
                .disabled(sync.running)
        } header: {
            Text("Zweites Gerät")
        } footer: {
            Text("Schlüssel sicher getrennt vom Ordner aufbewahren. Nicht im Chat teilen. Auf dem zweiten Gerät „Verbinden“ wählen und denselben Ordner öffnen.")
        }
    }
}
