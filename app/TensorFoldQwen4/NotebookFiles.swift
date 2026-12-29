import Foundation
import Darwin

struct NotebookRequest: Decodable, Sendable {
    let path: String?
    let text: String?
    let query: String?
    let name: String?
    let date: String?
    let stamp: String?
    let kind: String?
    let at: Int?
    let old: String?
    let lines: [String]?
    let png: String?
}

struct NotebookRow: Codable, Sendable {
    let path: String
    let text: String
    let stamp: String
    let mtime: Double
    let truncated: Bool
}

struct NotebookFiles: Sendable {
    let folder: DeviceFolder
    let scope: UUID
    private var vault: ObsidianVault { ObsidianVault(folder: folder) }
    private var preferenceFile: String { "Wiki-" + scope.uuidString }
    private static let limit = 2 * 1024 * 1024

    func catalog() throws -> (rows: [NotebookRow], skipped: Int) {
        var queue = [[String]()]
        var cursor = 0, left = 16 * 1024 * 1024, skipped = 0
        var rows = [NotebookRow]()
        while cursor < queue.count && rows.count < 8192 && left > 0 {
            try Task.checkCancellation()
            let route = queue[cursor]
            cursor += 1
            guard let page = try? folder.contents(route, limit: 8192) else {
                if route.isEmpty { throw CocoaError(.fileReadNoPermission) }
                skipped += 1
                continue
            }
            if page.truncated { skipped += 1 }
            for item in page.entries {
                try Task.checkCancellation()
                let parts = route + [item.name]
                if item.directory {
                    if parts.count < 31 && queue.count < 2048 { queue.append(parts) } else { skipped += 1 }
                    continue
                }
                let path = parts.joined(separator: "/")
                guard path.lowercased().hasSuffix(".md") || WikiMaintenance.input(path) else { continue }
                if rows.count >= 8192 || left <= 0 { skipped += 1; break }
                do {
                    let url = try folder.checked(parts, directory: false)
                    let info = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey,.ubiquitousItemDownloadingStatusKey])
                    guard info.ubiquitousItemDownloadingStatus != .notDownloaded else { skipped += 1; continue }
                    let limit = min(left, 256 * 1024)
                    let text = try vault.read(path, limit: limit, preview: true, dashboard: true)
                    let truncated = (info.fileSize ?? 0) > limit
                    if truncated { skipped += 1 }
                    let time = (info.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000
                    rows.append(NotebookRow(path: path, text: text, stamp: WikiMaintenance.digest(text), mtime: time, truncated: truncated))
                    left -= text.utf8.count
                } catch is CancellationError { throw CancellationError() }
                catch { skipped += 1 }
            }
        }
        return (rows, skipped + queue.count - cursor)
    }

    private func createFolder(_ parts: [String]) throws {
        for i in parts.indices {
            let parent = try vault.directory(Array(parts.prefix(i)))
            defer { try? parent.close() }
            let made = parts[i].withCString { mkdirat(parent.fileDescriptor, $0, mode_t(0o700)) }
            guard made == 0 || errno == EEXIST else { throw CocoaError(.fileWriteNoPermission) }
            _ = try folder.checked(Array(parts.prefix(i + 1)), directory: true)
        }
    }

    private func create(_ parts: [String], data: Data) throws {
        let handle = try vault.note(parts, create: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        _ = try folder.checked(parts, directory: false)
    }

    private func revise(_ path: String, expected: String, transform: (String) throws -> String) throws {
        let parts = try vault.components(path)
        guard parts.first?.lowercased() != "raw", let name = parts.last,
              !["agents.md","schema.md","index.md","overview.md","log.md"].contains(name.lowercased()) else { throw CocoaError(.fileWriteNoPermission) }
        _ = try folder.checked(parts, directory: false)
        let parent = try vault.directory(Array(parts.dropLast()))
        defer { try? parent.close() }
        let fd = name.withCString { Darwin.openat(parent.fileDescriptor, $0, O_RDWR | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC) }
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_nlink == 1, info.st_size <= Self.limit else { throw CocoaError(.fileReadNoPermission) }
        let original = try handle.read(upToCount: Self.limit + 1) ?? Data()
        let bom = original.starts(with: [0xef,0xbb,0xbf])
        guard original.count == info.st_size, let text = String(data: Data(original.dropFirst(bom ? 3 : 0)), encoding: .utf8),
              WikiMaintenance.digest(text) == expected else { throw CocoaError(.fileWriteFileExists) }
        let changed = try transform(text)
        var data = Data(original.prefix(bom ? 3 : 0))
        data.append(contentsOf: changed.utf8)
        guard data.count <= Self.limit else { throw CocoaError(.fileWriteOutOfSpace) }
        var backup = URL.applicationSupportDirectory.appendingPathComponent("Notizsicherungen/" + scope.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try backup.setResourceValues(values)
        try original.write(to: backup.appendingPathComponent(UUID().uuidString + ".md"), options: [.withoutOverwriting,.completeFileProtection])
        try handle.seek(toOffset: 0)
        guard try handle.read(upToCount: Self.limit + 1) == original else { throw CocoaError(.fileWriteFileExists) }
        try Task.checkCancellation()
        func replace(_ data: Data) throws {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: data)
            try handle.truncate(atOffset: UInt64(data.count))
            try handle.synchronize()
        }
        do { try replace(data) }
        catch { try? replace(original); throw error }
    }

    static func patch(_ current: String, _ args: NotebookRequest) throws -> String {
        guard let at = args.at, let next = args.lines, let previous = args.old,
              (1...2).contains(next.count), next.allSatisfy({ !$0.contains(where: { $0.isNewline }) && $0.utf8.count <= 8000 }) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        // Preserve the original BOM and mixed line endings outside the edited line.
        let bom = current.hasPrefix("\u{FEFF}") ? "\u{FEFF}" : ""
        let original = String(current.dropFirst(bom.count))
        var bytes = Data(original.utf8)
        let lines = bytes.split(separator: 10, omittingEmptySubsequences: false)
        guard lines.indices.contains(at) else { throw CocoaError(.fileReadCorruptFile) }
        let affected = lines[at]
        let suffix = affected.last == 13 ? "\r" : ""
        guard String(decoding: affected, as: UTF8.self) == previous + suffix else { throw CocoaError(.fileReadCorruptFile) }
        if args.kind == "status" || args.kind == "confidence" {
            let confidence = args.kind == "confidence"
            let pattern = confidence ? #"(?i)^confidence\s*:"# : #"(?i)^status\s*:"#
            let permitted = confidence ? ["confidence: confirmed", "confidence: mixed", "confidence: impression", "confidence: unconfirmed"] : ["status: active","status: partial","status: unconfirmed","status: archived"]
            let rows = lines.prefix(151).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard next.count == 1, at > 0, at < 150, rows[0] == "---",
                  let end = rows.dropFirst().firstIndex(of: "---"), at < end,
                  previous.range(of: pattern, options: .regularExpression) != nil,
                  permitted.contains(next[0]) else {
                throw CocoaError(.fileWriteNoPermission)
            }
        } else {
            guard args.kind == "task", previous.range(of: #"^\s*(?:[-*+]|\d+\.)\s+\[[ xX]\]\s+.+"#, options: .regularExpression) != nil,
                  let hit = previous.range(of: #"\[[ xX]\]"#, options: .regularExpression) else { throw CocoaError(.fileWriteNoPermission) }
            let pending = previous[hit] == "[ ]"
            guard next[0] == previous.replacingCharacters(in: hit, with: pending ? "[x]" : "[ ]") else { throw CocoaError(.fileWriteNoPermission) }
            if next.count == 2 {
                let pattern = #"\d{4}-\d\d-\d\d"#
                guard pending, previous.contains("🔁") || previous.contains("repeat::"),
                      next[1].replacingOccurrences(of: pattern, with: "DATE", options: .regularExpression) ==
                        (previous.range(of: pattern, options: .regularExpression) == nil ? previous + " 📅 DATE" :
                         previous.replacingOccurrences(of: pattern, with: "DATE", options: .regularExpression)) else { throw CocoaError(.fileWriteNoPermission) }
            }
        }
        let separator = !suffix.isEmpty || (at == lines.count - 1 && original.contains("\r\n")) ? "\r\n" : "\n"
        let replacement = next.joined(separator: separator) + suffix
        bytes.replaceSubrange(affected.startIndex..<affected.endIndex, with: replacement.utf8)
        return bom + String(decoding: bytes, as: UTF8.self)
    }
    private func save(_ args: NotebookRequest) throws -> String {
        guard let kind = args.kind, ["base","canvas","md","daily","weekly"].contains(kind),
              let text = args.text, !text.isEmpty, text.utf8.count <= 900_000, !text.contains("\u{0}") else { throw CocoaError(.fileWriteNoPermission) }
        let id = String(UUID().uuidString.prefix(8))
        if kind == "base" {
            #if os(macOS)
            let template = URL(fileURLWithPath: "Dashboard.base")
            #else
            guard let template = Bundle.main.url(forResource: "Dashboard", withExtension: "base") else { throw CocoaError(.fileReadNoSuchFile) }
            #endif
            guard try Data(contentsOf: template) == Data(text.utf8) else { throw CocoaError(.fileReadCorruptFile) }
            let path = "TensorFold Wiki " + id + ".base"
            try create([path], data: Data(text.utf8))
            return path
        }
        let route = kind == "daily" ? ["TensorFold","Tagesnotizen"] :
            (kind == "weekly" ? ["TensorFold","Wochenberichte"] : ["TensorFold"])
        try createFolder(route)
        if kind == "daily" || kind == "weekly" {
            guard let day = args.date, day.range(of: #"^\d{4}-\d\d-\d\d$"#, options: .regularExpression) != nil else { throw CocoaError(.fileWriteNoPermission) }
            let parts = route + [day + ".md"]
            let path = parts.joined(separator: "/")
            if let expected = args.stamp, !expected.isEmpty {
                guard kind == "daily" else { throw CocoaError(.fileWriteNoPermission) }
                try revise(path, expected: expected) { $0 + text }
            } else { try create(parts, data: Data(text.utf8)) }
            return path
        }
        if kind == "canvas" {
            struct Canvas: Decodable {
                struct Node: Decodable { let id: String; let type: String; let file: String }
                struct Edge: Decodable { let fromNode: String; let toNode: String }
                let nodes: [Node]
                let edges: [Edge]
            }
            let canvas = try JSONDecoder().decode(Canvas.self, from: Data(text.utf8))
            let keys = Set(canvas.nodes.map(\.id))
            guard (1...32).contains(keys.count), keys.count == canvas.nodes.count, canvas.edges.count <= 32,
                  canvas.edges.allSatisfy({ keys.contains($0.fromNode) && keys.contains($0.toNode) }) else { throw CocoaError(.fileReadCorruptFile) }
            for node in canvas.nodes {
                guard node.type == "file", node.id.count == 16, node.id.allSatisfy(\.isHexDigit) else { throw CocoaError(.fileReadCorruptFile) }
                _ = try folder.checked(vault.components(node.file, allowRaw: true), directory: false)
            }
        }
        let cleaned = (args.name ?? "Notiz").split { !$0.isNumber && !$0.isLetter && $0 != "-" }.joined(separator: " ")
        let short = String(cleaned.prefix(48))
        let stem = String(ISO8601DateFormatter().string(from: Date()).prefix(10)) + " " + (short.isEmpty ? "Notiz" : short) + " " + id
        let parts = route + [stem + "." + kind]
        var value = text
        if let png = args.png {
            guard kind == "md", png.utf8.count <= 2_000_000, let image = Data(base64Encoded: png),
                  image.count > 32, image.starts(with: [137,80,78,71,13,10,26,10]),
                  Array(image[16..<24]) == [0,0,3,192,0,0,2,28] else { throw CocoaError(.fileReadCorruptFile) }
            try create(route + [stem + ".png"], data: image)
            value += "\n![[TensorFold/" + stem + ".png]]\n"
        }
        try create(parts, data: Data(value.utf8))
        return parts.joined(separator: "/")
    }

    private func mutate(_ action: String, _ args: NotebookRequest) throws -> String {
        let root = try folder.checked([], directory: true)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var problem: NSError?
        var outcome: Result<String, Error>?
        coordinator.coordinate(writingItemAt: root, options: [], error: &problem) { scope in
            outcome = Result {
                try Task.checkCancellation()
                guard scope.resolvingSymlinksInPath().standardizedFileURL.path ==
                        root.resolvingSymlinksInPath().standardizedFileURL.path else { throw CocoaError(.fileWriteNoPermission) }
                if action == "save" { return try self.save(args) }
                guard action == "patch", let path = args.path, let expected = args.stamp else { throw CocoaError(.fileWriteNoPermission) }
                try self.revise(path, expected: expected) { try Self.patch($0, args) }
                return path
            }
        }
        if let problem { throw problem }
        guard let outcome else { throw CocoaError(.fileWriteNoPermission) }
        return try outcome.get()
    }

    func respond(_ action: String, _ args: NotebookRequest) throws -> Data {
        switch action {
        case "list":
            struct Result: Encodable { let rows: [NotebookRow]; let skipped: Int; let vault: String; let prefs: String }
            let page = try catalog()
            let prefs = try AssistantFiles.read(preferenceFile, fallback: "")
            return try JSONEncoder().encode(Result(rows: page.rows, skipped: page.skipped, vault: folder.root.lastPathComponent, prefs: prefs))
        case "related":
            guard let memory = SemanticMemory.shared, let query = args.query, query.count <= 1200 else { throw CocoaError(.fileReadCorruptFile) }
            let question = memory.embed(query)
            let synonyms = question == nil ? [:] : SemanticMemory.alternatives(query)
            var scores = [(String, Float)]()
            for row in try catalog().rows {
                try Task.checkCancellation()
                let title = ((row.path as NSString).lastPathComponent as NSString).deletingPathExtension
                let base = max(SemanticMemory.cosine(question, memory.embed(title)) * 0.94,
                                SemanticMemory.cosine(question, memory.embed(row.text)))
                let score = SemanticMemory.score(base, alternatives: synonyms, text: title + " " + String(row.text.prefix(4096)))
                if score >= SemanticMemory.minimum { scores.append((row.path, score)) }
            }
            let paths = scores.sorted { $0.1 > $1.1 }.prefix(32).map { $0.0 }
            return try JSONEncoder().encode(["paths": paths])
        case "prefs":
            guard let text = args.text, text.utf8.count < 24000 else { throw CocoaError(.fileWriteNoPermission) }
            try AssistantFiles.write(text, file: preferenceFile)
            return Data("{}".utf8)
        case "save","patch":
            let path = try mutate(action, args)
            return try JSONEncoder().encode(["path": path])
        default: throw CocoaError(.fileReadNoPermission)
        }
    }
}
