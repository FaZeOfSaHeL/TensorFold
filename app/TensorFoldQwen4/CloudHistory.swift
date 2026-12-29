import Foundation
#if canImport(CryptoKit)
import CryptoKit

enum CloudRecordCodec {
    static let header = Data("TensorFold-Sync-v1".utf8)

    static func seal(_ raw: Data, key: Data) throws -> Data {
        guard key.count == 32 else { throw CocoaError(.fileWriteUnknown) }
        let box = try AES.GCM.seal(raw, using: SymmetricKey(data: key), authenticating: header)
        guard let combined = box.combined else { throw CocoaError(.fileWriteUnknown) }
        return combined
    }

    static func open(_ data: Data, key: Data) throws -> Data {
        guard key.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: header)
    }
}
#endif

/// An allowlist, not a ChatThread export. Never encode drafts, files, raw tool data,
/// previous replies, thinking, model settings or the local context summary.
struct CloudTranscript: Codable, Equatable {
    struct Line: Codable, Equatable {
        let id: UUID
        let role: String
        let content: String
    }

    let id: UUID
    let title: String
    let project: String?
    let lines: [Line]

    init?(_ thread: ChatThread) {
        guard thread.isActive, !thread.messages.isEmpty else { return nil }
        id = thread.id
        title = thread.title
        project = thread.project
        lines = thread.messages.map { Line(id: $0.id, role: $0.role, content: $0.content) }
        guard valid else { return nil }
    }

    var valid: Bool {
        guard !lines.isEmpty, lines.count <= 20_000, lines.count.isMultiple(of: 2),
              title.utf8.count <= 4096, (project?.utf8.count ?? 0) <= 4096 else { return false }
        var ids = Set<UUID>()
        var bytes = 0
        for (index, line) in lines.enumerated() {
            guard line.role == (index.isMultiple(of: 2) ? "user" : "assistant"),
                  !line.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  ids.insert(line.id).inserted else { return false }
            bytes += line.content.utf8.count
            if bytes > 2_000_000 { return false }
        }
        return true
    }

    /// Only append to a matching history. Local-only metadata and drafts survive.
    func thread(merging original: ChatThread? = nil, conflictID: UUID? = nil) -> ChatThread? {
        guard valid else { return nil }
        let now = Date()
        var result = original ?? ChatThread(id: conflictID ?? id, title: title, createdAt: now,
                                           updatedAt: now, compactedSummary: "", messages: [])
        if let original {
            guard conflictID == nil, original.id == id, let current = CloudTranscript(original),
                  lines.starts(with: current.lines) else { return nil }
        }
        result.title = conflictID == nil ? title : "Konflikt · " + title
        result.customTitle = result.title
        result.project = project
        result.updatedAt = now
        let additions = lines.dropFirst(result.messages.count)
        for line in additions {
            result.messages.append(PersistedMessage(id: conflictID == nil ? line.id : UUID(), role: line.role,
                                                    content: line.content, thinking: "", toolRecords: [],
                                                    statsLine: "", hitMaxOutput: false))
        }
        return result
    }
}

/// Each encrypted file is one immutable revision. Concurrent writers create
/// different leaves. Device clocks are never used to resolve a conflict.
struct CloudRevision: Codable {
    let id: UUID
    let parent: UUID?
    let text: CloudTranscript

    init(text: CloudTranscript, parent: UUID? = nil) {
        self.id = UUID()
        self.parent = parent
        self.text = text
    }
}

struct CloudPlan {
    var upload: CloudRevision?
    var install: ChatThread?
    var checkpoint: UUID?
    var conflicts: [CloudRevision] = []
    var deferred = false

    static func plan(local: ChatThread?, cursor: UUID?, versions: [CloudRevision]) -> Self {
        var plan = Self()
        let ours = local.flatMap { CloudTranscript($0) }
        guard local == nil || ours != nil else { return Self(deferred: true) }
        let id = local?.id ?? versions.first?.text.id
        var table: [UUID: CloudRevision] = [:]
        var parents = Set<UUID>()
        for item in versions {
            guard item.text.valid, item.text.id == id, item.id != id, table[item.id] == nil else {
                return Self(deferred: true)
            }
            table[item.id] = item
            if let parent = item.parent { parents.insert(parent) }
        }
        guard parents.isSubset(of: Set(table.keys)) else { return Self(deferred: true) }
        if let cursor, table[cursor] == nil || local == nil { return Self(deferred: true) }
        let tips = versions.filter { !parents.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
        if tips.isEmpty {
            guard versions.isEmpty, let ours else { return Self(deferred: true) }
            plan.upload = CloudRevision(text: ours)
            plan.checkpoint = plan.upload?.id
            return plan
        }
        func descendsFromCursor(_ item: CloudRevision) -> Bool {
            guard let cursor else { return true }
            var ancestor: CloudRevision? = item
            for _ in 0..<table.count {
                guard let version = ancestor else { return false }
                if version.id == cursor { return true }
                ancestor = version.parent.flatMap { table[$0] }
            }
            return false
        }
        let candidates = tips.filter(descendsFromCursor)
        guard let chosen = candidates.first(where: { $0.text == ours }) ?? candidates.first else {
            return Self(deferred: true)
        }
        let base = cursor.flatMap { table[$0]?.text }
        if let ours, chosen.text != ours,
           base != ours || chosen.text.thread(merging: local) == nil {
            // Both sides changed, or a revision replaced existing text. Preserve
            // local data, publish it once if needed, and retain the other branch.
            if ours != base || chosen.id != cursor {
                plan.upload = CloudRevision(text: ours, parent: cursor)
                plan.checkpoint = plan.upload?.id
            }
            plan.conflicts = tips.filter { $0.text != ours && $0.id != cursor }
        } else {
            if chosen.text != ours { plan.install = chosen.text.thread(merging: local) }
            plan.checkpoint = chosen.id
            plan.conflicts = tips.filter { $0.id != chosen.id && $0.text != chosen.text }
        }
        return plan
    }
}
