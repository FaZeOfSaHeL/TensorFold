import Foundation

/// Local provenance only. No raw excerpt is ever written to chat history.
struct VaultCitation: Identifiable, Codable, Sendable {
    let id: UUID
    let vault: UUID
    let line: Int
    let signature: String
    let passage: String
    let semantic: Bool
}

struct ToolExecutionRecord: Identifiable, Codable {
    var id = UUID()
    let name: String
    let argumentsSummary: String
    let output: String
    let durationMs: Double
    let isError: Bool
    var citations: [VaultCitation]? = nil
}

struct AttachedDocument: Identifiable, Equatable, Codable {
    var id = UUID()
    let filename: String
    let text: String
    let pageCount: Int?
    let wasTruncated: Bool

    // Retaining source text in the shared Documents folder requires an explicit choice.
    var keepInHistory = false
    var retainedCopy: AttachedDocument? { keepInHistory ? self : nil }

    var charCount: Int { text.count }
    var estimatedTokens: Int { max(1, text.count / 4) }
}

struct DraftSnapshot: Codable {
    var text: String
    var document: AttachedDocument?
    var photo: Data?
}

struct ReplySnapshot: Codable {
    var content: String
    var thinking: String
    var toolRecords: [ToolExecutionRecord]
    var statsLine: String
    var hitMaxOutput: Bool
}

/// The selected version lives in the message's original fields, keeping old readers compatible.
struct ReplyVersions: Codable {
    private(set) var others: [ReplySnapshot] = []
    private(set) var index: Int = 0
    var count: Int { others.count + 1 }

    mutating func recordReplacement(of current: ReplySnapshot) {
        others.insert(current, at: min(max(index, 0), others.count))
        index = others.count
    }

    mutating func select(_ position: Int, replacing current: ReplySnapshot) -> ReplySnapshot? {
        guard (0..<count).contains(position), position != index else { return nil }
        others.insert(current, at: min(max(index, 0), others.count))
        index = position
        return others.remove(at: position)
    }
}

struct PersistedMessage: Identifiable, Codable {
    var id: UUID
    let role: String
    var content: String
    var thinking: String
    var toolRecords: [ToolExecutionRecord]
    var statsLine: String
    var hitMaxOutput: Bool
    var imageFilename: String?
    var attachmentTitle: String?
    var document: AttachedDocument? = nil
    var versions: ReplyVersions? = nil
}

struct ChatThread: Identifiable, Codable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var compactedSummary: String
    var messages: [PersistedMessage]
    var compactedThroughCount: Int? = nil
    var draft: DraftSnapshot? = nil
    var project: String? = nil
    var customTitle: String? = nil
    var pinned: Bool? = nil
    var archived: Bool? = nil
    var trashedAt: Date? = nil

    var isActive: Bool { archived != true && trashedAt == nil }

    static func sortedForLibrary(_ lhs: Self, _ rhs: Self) -> Bool {
        if (lhs.pinned == true) != (rhs.pinned == true) { return lhs.pinned == true }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    var safeForStorage: Self {
        var thread = self
        if var draft = thread.draft {
            draft.document = draft.document?.retainedCopy
            thread.draft = draft
        }
        for index in thread.messages.indices where thread.messages[index].document?.keepInHistory == false {
            thread.messages[index].document = nil
        }
        return thread
    }

    // A legacy summary does not identify its last turn. Replay conservatively.
    var replayStart: Int {
        guard !compactedSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let count = compactedThroughCount, (0...messages.count).contains(count)
        else { return 0 }
        return count
    }

    func toMarkdown() -> String {
        var out: [String] = ["# \(title)", ""]
        if !compactedSummary.isEmpty {
            out.append("> Compacted earlier context summary:")
            out.append("> \(compactedSummary.replacingOccurrences(of: "\n", with: "\n> "))")
            out.append("")
        }
        for msg in messages {
            let speaker = msg.role == "user" ? "User" : "Assistant"
            out.append("## \(speaker)")
            if let att = msg.attachmentTitle, !att.isEmpty {
                out.append("*Attached: \(att)*")
            }
            if !msg.thinking.isEmpty {
                out.append("<details><summary>Thinking</summary>\n\n\(msg.thinking)\n\n</details>")
            }
            if !msg.content.isEmpty {
                out.append(msg.content)
            }
            if !msg.statsLine.isEmpty {
                out.append("_\(msg.statsLine)_")
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }
}

final class ChatStore {
    private var writeOptions: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtection]
        #else
        return .atomic
        #endif
    }

    private let chatsDir: URL
    let imagesDir: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(documentsURL: URL) {
        self.chatsDir = documentsURL.appendingPathComponent("Chats", isDirectory: true)
        self.imagesDir = chatsDir.appendingPathComponent("Images", isDirectory: true)
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.encoder.outputFormatting = [.sortedKeys]
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
    }

    func loadAllThreads() throws -> (threads: [ChatThread], unreadable: Int) {
        try prepare()
        let urls = try FileManager.default.contentsOfDirectory(
            at: chatsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        var loaded: [ChatThread] = []
        var unreadable = 0
        for url in urls where url.pathExtension == "json" {
            do {
                let thread = try decoder.decode(ChatThread.self, from: Data(contentsOf: url))
                guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) == thread.id else {
                    unreadable += 1
                    continue
                }
                loaded.append(thread.safeForStorage)
            } catch {
                unreadable += 1
            }
        }
        return (loaded.sorted { $0.updatedAt > $1.updatedAt }, unreadable)
    }

    private func url(for thread: ChatThread) -> URL {
        chatsDir.appendingPathComponent("\(thread.id.uuidString).json")
    }

    private var backupsDir: URL { chatsDir.appendingPathComponent("Sicherungen", isDirectory: true) }

    private func backupURL(id: UUID, manual: Bool) -> URL {
        let suffix = manual ? "-manuell.json" : "-auto.json"
        return backupsDir.appendingPathComponent(id.uuidString + suffix)
    }

    func backup(_ thread: ChatThread, manual: Bool = true) throws {
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        var stored = thread.safeForStorage
        if !manual { stored.draft = nil }
        try encoder.encode(stored).write(to: backupURL(id: thread.id, manual: manual), options: writeOptions)
    }

    struct Backup: Identifiable {
        let thread: ChatThread
        let manual: Bool
        let date: Date
        var id: String { thread.id.uuidString + (manual ? "-manual" : "-auto") }
    }

    func backups() throws -> [Backup] {
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let urls = try FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: [.contentModificationDateKey])
        return urls.compactMap { url -> Backup? in
            let manual = url.lastPathComponent.hasSuffix("-manuell.json")
            guard let data = try? Data(contentsOf: url),
                  let thread = try? decoder.decode(ChatThread.self, from: data),
                  url.lastPathComponent == backupURL(id: thread.id, manual: manual).lastPathComponent else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? thread.updatedAt
            return Backup(thread: thread.safeForStorage, manual: manual, date: date)
        }.sorted { $0.date > $1.date }
    }

    /// Branches and restored copies have their own image IDs. Never overwrite the source.
    func makeCopy(of source: ChatThread, title: String) throws -> ChatThread {
        var copy = source.safeForStorage
        copy.id = UUID()
        copy.title = title
        copy.customTitle = title
        copy.pinned = nil
        copy.trashedAt = nil
        copy.archived = nil
        copy.createdAt = Date()
        copy.updatedAt = copy.createdAt
        var added: [URL] = []
        do {
            for idx in copy.messages.indices {
                let old = copy.messages[idx]
                let newID = UUID()
                if let name = old.imageFilename {
                    guard name == Self.imageName(old.id) else { throw CocoaError(.fileReadCorruptFile) }
                    let newName = Self.imageName(newID)
                    let newPath = imagesDir.appendingPathComponent(newName)
                    try FileManager.default.copyItem(at: imagesDir.appendingPathComponent(name), to: newPath)
                    added.append(newPath)
                    copy.messages[idx].imageFilename = newName
                }
                copy.messages[idx].id = newID
            }
            try saveThread(copy)
            return copy
        } catch {
            for file in added { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    func saveThread(_ input: ChatThread) throws {
        try prepare()
        let thread = input.safeForStorage
        let path = url(for: thread)
        if FileManager.default.fileExists(atPath: path.path) {
            let previous = try decoder.decode(ChatThread.self, from: Data(contentsOf: path))
            guard previous.id == thread.id else { throw CocoaError(.fileReadCorruptFile) }
            // Preserve the previous committed conversation. Debounced draft updates
            // must not rotate a useful backup or keep a discarded private draft.
            if !previous.messages.isEmpty {
                var before = previous.safeForStorage
                var after = thread
                before.draft = nil
                after.draft = nil
                after.updatedAt = before.updatedAt
                if try encoder.encode(before) != encoder.encode(after) {
                    try backup(before, manual: false)
                }
            } else if !thread.messages.isEmpty {
                try backup(thread, manual: false)
            }
        } else if !thread.messages.isEmpty {
            try backup(thread, manual: false)
        }
        try encoder.encode(thread).write(to: path, options: writeOptions)
    }

    // Only operate on image files created for this specific message.
    static func imageName(_ id: UUID) -> String { "\(id.uuidString).jpg" }

    func deleteThread(_ thread: ChatThread) throws -> Int {
        try FileManager.default.removeItem(at: url(for: thread))
        var leftovers = 0
        for m in thread.messages {
            guard let name = m.imageFilename, name == Self.imageName(m.id) else { continue }
            let image = imagesDir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: image.path) else { continue }
            do { try FileManager.default.removeItem(at: image) }
            catch { leftovers += 1 }
        }
        return leftovers
    }

    func storeImageData(_ data: Data, messageId: UUID) throws -> String {
        try prepare()
        let name = Self.imageName(messageId)
        try data.write(to: imagesDir.appendingPathComponent(name), options: writeOptions)
        return name
    }
}
