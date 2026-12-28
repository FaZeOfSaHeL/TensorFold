import Foundation

struct ToolExecutionRecord: Identifiable, Codable {
    var id = UUID()
    let name: String
    let argumentsSummary: String
    let output: String
    let durationMs: Double
    let isError: Bool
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
}

struct ChatThread: Identifiable, Codable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var compactedSummary: String
    var messages: [PersistedMessage]
    var compactedThroughCount: Int? = nil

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
    private let chatsDir: URL
    let imagesDir: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(documentsURL: URL) {
        self.chatsDir = documentsURL.appendingPathComponent("Chats", isDirectory: true)
        self.imagesDir = chatsDir.appendingPathComponent("Images", isDirectory: true)
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.encoder.outputFormatting = [.prettyPrinted]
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
                loaded.append(thread)
            } catch {
                unreadable += 1
            }
        }
        return (loaded.sorted { $0.updatedAt > $1.updatedAt }, unreadable)
    }

    private func url(for thread: ChatThread) -> URL {
        chatsDir.appendingPathComponent("\(thread.id.uuidString).json")
    }

    func saveThread(_ thread: ChatThread) throws {
        try prepare()
        try encoder.encode(thread).write(to: url(for: thread), options: .atomic)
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
        try data.write(to: imagesDir.appendingPathComponent(name), options: .atomic)
        return name
    }
}
