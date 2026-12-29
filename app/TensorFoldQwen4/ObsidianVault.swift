import Foundation
import Darwin

/// The caller owns the selected folder's security scope. No bookmarks,
/// automatic indexing, edits to existing notes or requests to Obsidian.
struct ObsidianVault: Sendable {
    let folder: DeviceFolder

    private enum Issue: LocalizedError {
        case path, unreadable, invalid, size, write
        var errorDescription: String? {
            switch self {
            case .path: return "Wähle eine Markdown-Datei im freigegebenen Vault. Verknüpfungen sind ausgeschlossen."
            case .unreadable: return "Notiz nicht verfügbar. Prüfe, ob die Datei lokal geladen ist."
            case .invalid: return "Die Notiz muss lesbaren UTF-8-Text enthalten."
            case .size: return "Die neue Notiz darf höchstens 2 MB Text enthalten."
            case .write: return "Die neue Notiz konnte nicht erstellt werden. Prüfe Schreibzugriff und Speicherplatz."
            }
        }
    }

    private static let output = "TensorFold"
    private static let readLimit = 120_000
    private static let writeLimit = 2 * 1024 * 1024

    /// Only list metadata. No file contents, wikilinks, frontmatter or embeds
    /// are inspected to build this index. The UI can refilter the returned paths.
    func list() throws -> [String] { try list(filter: "") }

    func list(filter: String) throws -> [String] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        var queue: [[String]] = [[]]
        var cursor = 0
        var visited = 0
        var paths = [String]()
        while cursor < queue.count && paths.count < 2_000 && visited < 10_000 {
            try Task.checkCancellation()
            let parts = queue[cursor]
            cursor += 1
            let page: DeviceFolder.Page
            do { page = try folder.contents(parts) }
            catch {
                if parts.isEmpty || error is CancellationError { throw error }
                continue // A single inaccessible subfolder need not hide other notes.
            }
            visited += page.skipped
            for entry in page.entries {
                guard visited < 10_000, paths.count < 2_000 else { break }
                visited += 1
                let route = parts + [entry.name]
                if entry.directory {
                    if route.count < 32 && queue.count < 512 { queue.append(route) }
                } else if entry.name.lowercased().hasSuffix(".md") {
                    let path = route.joined(separator: "/")
                    if query.isEmpty || path.localizedCaseInsensitiveContains(query) { paths.append(path) }
                }
            }
        }
        return paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func components(_ path: String, allowRaw: Bool = false) throws -> [String] {
        guard path.utf8.count <= 8192 else { throw Issue.path }
        let lower = path.lowercased()
        guard lower.hasSuffix(".md") || (allowRaw && lower.hasPrefix("raw/") && lower.hasSuffix(".txt")) else {
            throw Issue.path
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...32).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("\\") &&
                  $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { throw Issue.path }
        return parts
    }

    /// Keep a descriptor for each parent while opening the next component.
    /// An alias, symlink or a swapped directory cannot redirect a final open.
    func directory(_ parts: [String]) throws -> FileHandle {
        _ = try folder.checked(parts, directory: true)
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let first = folder.root.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, flags)
        }
        guard first >= 0 else { throw Issue.path }
        var parent = FileHandle(fileDescriptor: first, closeOnDealloc: true)
        for component in parts {
            let next = component.withCString { Darwin.openat(parent.fileDescriptor, $0, flags) }
            guard next >= 0 else { throw Issue.path }
            parent = FileHandle(fileDescriptor: next, closeOnDealloc: true)
        }
        return parent
    }

    func note(_ parts: [String], create: Bool) throws -> FileHandle {
        guard let leaf = parts.last else { throw Issue.path }
        if !create { _ = try folder.checked(parts, directory: false) }
        let parent = try directory(Array(parts.dropLast()))
        defer { try? parent.close() }
        let flags = O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        let descriptor = leaf.withCString { name -> Int32 in
            if create {
                return Darwin.openat(parent.fileDescriptor, name, flags | O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
            }
            return Darwin.openat(parent.fileDescriptor, name, flags | O_RDONLY)
        }
        guard descriptor >= 0 else { throw create ? Issue.write : Issue.unreadable }
        let result = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_nlink == 1 else {
            try? result.close()
            throw Issue.path
        }
        return result
    }

    func read(_ path: String) throws -> String {
        try read(path, limit: Self.readLimit, preview: true)
    }

    /// Automatic retrieval indexes only complete, bounded notes. The manual
    /// preview continues to use its much smaller, visibly truncated excerpt.
    func read(_ path: String, limit: Int, preview: Bool, dashboard: Bool = false) throws -> String {
        try Task.checkCancellation()
        let parts = try components(path, allowRaw: !preview || dashboard)
        let file = try folder.checked(parts, directory: false)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var issue: NSError?
        var result: Result<String, Error>?
        coordinator.coordinate(readingItemAt: file, options: [], error: &issue) { url in
            result = Result {
                try Task.checkCancellation()
                guard url.resolvingSymlinksInPath().standardizedFileURL.path ==
                      file.resolvingSymlinksInPath().standardizedFileURL.path else { throw Issue.path }
                let handle = try self.note(parts, create: false)
                defer { try? handle.close() }
                var data = Data()
                while data.count <= limit {
                    try Task.checkCancellation()
                    guard let chunk = try handle.read(upToCount: min(65536, limit + 1 - data.count)), !chunk.isEmpty else { break }
                    data.append(chunk)
                }
                let truncated = data.count > limit
                if truncated && !preview { throw Issue.size }
                if truncated { data.removeLast() }
                guard !data.contains(0) else { throw Issue.invalid }
                // A UTF-8 scalar can straddle the preview boundary by 1–3 bytes.
                for drop in 0...(truncated ? 3 : 0) {
                    if var text = String(data: data.dropLast(drop), encoding: .utf8) {
                        if text.first == "\u{FEFF}" { text.removeFirst() }
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Issue.invalid }
                        if truncated { text += dashboard ? "\n\n[Auszug gekürzt]" : "\n\n[Auszug auf 120.000 Bytes gekürzt]" }
                        return text
                    }
                }
                throw Issue.invalid
            }
        }
        if let issue { throw issue }
        guard let result else { throw Issue.unreadable }
        return try result.get()
    }

    private static func safeTitle(_ title: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.formUnion(.nonBaseCharacters)
        allowed.insert(charactersIn: "-_")
        var value = ""
        for scalar in title.unicodeScalars.prefix(200) {
            if allowed.contains(scalar) { value.unicodeScalars.append(scalar) }
            else if !value.isEmpty && value.last != " " { value += " " }
            if value.utf8.count >= 96 { break }
        }
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Notiz" : cleaned
    }

    /// Explicit export only. Never replace, merge or append to an existing note.
    @discardableResult
    func create(title: String, text: String) throws -> String {
        guard text.utf8.count <= Self.writeLimit else { throw Issue.size }
        guard !text.contains("\u{0}"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Issue.invalid
        }
        let heading = Self.safeTitle(title)
        let date = Date()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = Calendar(identifier: .gregorian)
        stamp.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let name = "\(stamp.string(from: date)) \(heading) \(UUID().uuidString.prefix(8)).md"
        let created = ISO8601DateFormatter().string(from: date)
        let data = Data("---\ncreated: \(created)\ntags: [TensorFold]\n---\n\n# \(heading)\n\n\(text)\n".utf8)
        let root = try folder.checked([], directory: true)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var issue: NSError?
        var result: Result<String, Error>?
        coordinator.coordinate(writingItemAt: root, options: [], error: &issue) { current in
            result = Result {
                try Task.checkCancellation()
                guard current.resolvingSymlinksInPath().standardizedFileURL.path ==
                      root.resolvingSymlinksInPath().standardizedFileURL.path else { throw Issue.path }
                let parent = try self.directory([])
                defer { try? parent.close() }
                let made = Self.output.withCString { mkdirat(parent.fileDescriptor, $0, mode_t(0o700)) }
                guard made == 0 || errno == EEXIST else { throw Issue.write }
                let parts = [Self.output, name]
                try Task.checkCancellation()
                let file = try self.note(parts, create: true)
                do {
                    try file.write(contentsOf: data)
                    try file.synchronize()
                    try file.close()
                } catch {
                    try? file.close()
                    throw Issue.write
                }
                _ = try self.folder.checked(parts, directory: false)
                return parts.joined(separator: "/")
            }
        }
        if let issue { throw issue }
        guard let result else { throw Issue.write }
        return try result.get()
    }

    /// Use the vault's display name and a relative Markdown path. Never expose
    /// the device's absolute path, note content or an embedded link to the URI.
    func openURL(_ path: String, heading: String? = nil) -> URL? {
        guard let parts = try? components(path, allowRaw: true), (try? folder.checked(parts, directory: false)) != nil else { return nil }
        // A filesystem URL can expose a decomposed name, e.g. A + combining
        // diaeresis. Normalize only the URI, after validating the original file.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String? {
            text.precomposedStringWithCanonicalMapping.addingPercentEncoding(withAllowedCharacters: allowed)
        }
        var destination = path
        if let heading, !heading.isEmpty, heading.count <= 160,
           !heading.contains(where: { $0.isNewline || "#^%[]<>".contains($0) }),
           !path.contains("#"), path.lowercased().hasSuffix(".md") {
            destination += "#" + heading
        }
        guard let name = encode(folder.root.lastPathComponent), !name.isEmpty, let file = encode(destination) else { return nil }
        return URL(string: "obsidian://open?vault=\(name)&file=\(file)")
    }
}

extension ObsidianVault {
    /// Compare before append within one coordinated transaction. Retain the
    /// exact descriptors until the last flush so rollback never uses aliases.
    func applyWiki(_ plan: WikiPlan) throws {
        if plan.edits.isEmpty { return }
        guard !plan.inputs.isEmpty, plan.edits.count <= 27,
              Set(plan.edits.map(\.path)).count == plan.edits.count else { throw Issue.invalid }
        let root = try folder.checked([], directory: true)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var problem: NSError?
        var outcome: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: root, options: [], error: &problem) { scope in
            outcome = Result {
                guard scope.resolvingSymlinksInPath().standardizedFileURL.path ==
                        root.resolvingSymlinksInPath().standardizedFileURL.path else { throw Issue.path }
                func checkedData(_ handle: FileHandle) throws -> Data {
                    var info = stat()
                    guard fstat(handle.fileDescriptor, &info) == 0,
                          (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                          info.st_nlink == 1, info.st_size <= WikiMaintenance.fileLimit else { throw Issue.invalid }
                    try handle.seek(toOffset: 0)
                    var body = Data()
                    while body.count <= WikiMaintenance.fileLimit {
                        guard let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty else { break }
                        body.append(chunk)
                    }
                    guard body.count == info.st_size else { throw Issue.write }
                    return body
                }
                func verify(_ data: Data, _ expected: String) throws {
                    let content = data.starts(with: [0xef,0xbb,0xbf]) ? Data(data.dropFirst(3)) : data
                    guard content == Data(expected.utf8) else { throw Issue.write }
                }
                for (path, expected) in plan.inputs {
                    try Task.checkCancellation()
                    guard WikiMaintenance.input(path) else { throw Issue.invalid }
                    let handle = try self.note(self.components(path, allowRaw: true), create: false)
                    defer { try? handle.close() }
                    try verify(checkedData(handle), expected)
                }
                for edit in plan.edits {
                    let parts = try self.components(edit.path)
                    let source = parts.count == 3 && parts[0] == "Wiki" && parts[1] == "sources" &&
                        parts[2].hasPrefix("Source - ") && parts[2].contains(" - TF ") && edit.previous == nil
                    guard source || WikiMaintenance.hubs.contains(edit.path), !edit.addition.isEmpty,
                          edit.addition.utf8.count + (edit.previous?.utf8.count ?? 0) <= WikiMaintenance.fileLimit - 3 else { throw Issue.invalid }
                }
                for route in [[], ["Wiki"]] as [[String]] {
                    let parent = try self.directory(route)
                    defer { try? parent.close() }
                    let name = route.isEmpty ? "Wiki" : "sources"
                    let made = name.withCString { mkdirat(parent.fileDescriptor, $0, mode_t(0o700)) }
                    guard made == 0 || errno == EEXIST else { throw Issue.write }
                }
                struct Target {
                    let folder: FileHandle
                    let name: String
                    let handle: FileHandle
                    let old: Data
                    let created: Bool
                    let delta: Data
                }
                var targets = [Target]()
                defer { for item in targets { try? item.handle.close(); try? item.folder.close() } }
                do {
                    for edit in plan.edits {
                        try Task.checkCancellation()
                        let parts = try self.components(edit.path)
                        let name = parts.last!
                        let parent = try self.directory(Array(parts.dropLast()))
                        if edit.previous != nil { _ = try self.folder.checked(parts, directory: false) }
                        let flags = O_RDWR | O_APPEND | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC
                        let fd = name.withCString { leaf -> Int32 in
                            if edit.previous == nil {
                                return Darwin.openat(parent.fileDescriptor, leaf, flags | O_CREAT | O_EXCL, mode_t(0o600))
                            }
                            return Darwin.openat(parent.fileDescriptor, leaf, flags)
                        }
                        guard fd >= 0 else { throw Issue.write }
                        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                        let bytes = try checkedData(handle)
                        if let previous = edit.previous { try verify(bytes, previous) }
                        targets.append(Target(folder: parent, name: name, handle: handle, old: bytes,
                                              created: edit.previous == nil, delta: Data(edit.addition.utf8)))
                    }
                    for item in targets {
                        try Task.checkCancellation()
                        guard try checkedData(item.handle) == item.old else { throw Issue.write }
                        try item.handle.write(contentsOf: item.delta)
                        try item.handle.synchronize()
                        guard try checkedData(item.handle) == item.old + item.delta else { throw Issue.write }
                    }
                } catch {
                    for item in targets.reversed() {
                        guard let now = try? checkedData(item.handle), now.starts(with: item.old),
                              item.delta.starts(with: now.dropFirst(item.old.count)) else { continue }
                        if item.created {
                            var ref = stat(), found = stat()
                            if fstat(item.handle.fileDescriptor, &ref) == 0,
                               item.name.withCString({ fstatat(item.folder.fileDescriptor, $0, &found, AT_SYMLINK_NOFOLLOW) }) == 0,
                               found.st_dev == ref.st_dev && found.st_ino == ref.st_ino {
                                _ = item.name.withCString { unlinkat(item.folder.fileDescriptor, $0, 0) }
                            }
                        } else if now.count > item.old.count {
                            try? item.handle.truncate(atOffset: UInt64(item.old.count))
                            try? item.handle.synchronize()
                        }
                    }
                    throw error
                }
            }
        }
        if let problem { throw problem }
        guard let outcome else { throw Issue.write }
        try outcome.get()
    }
}

/// Session-only retrieval. Every search enumerates the currently granted tree.
/// The cache speeds up unchanged notes, never decides which notes still exist.
actor ObsidianIndex {
    struct Hit: Sendable {
        let path: String
        let text: String
        let semantic: Bool
        let line: Int
        let signature: String
        let passage: String
    }

    struct Located: Sendable {
        let sameFile: Bool
        let samePassage: Bool
        let line: Int
        let heading: String?
        let text: String
    }

    struct ResultPage: Sendable {
        let hits: [Hit]
        let count: Int
        let skipped: Int
        let vectors: Bool
    }

    private struct Stamp: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let bytes: Int64
        let modified: Int
        let modifiedNS: Int
        let changed: Int
        let changedNS: Int

        init(_ url: URL) throws {
            var info = stat()
            let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return Darwin.lstat(path, &info)
            }
            guard status == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  info.st_nlink == 1, info.st_size > 0, info.st_size <= Int64(ObsidianIndex.noteLimit) else {
                throw CocoaError(.fileReadNoPermission)
            }
            device = Int32(info.st_dev)
            inode = UInt64(info.st_ino)
            bytes = Int64(info.st_size)
            modified = Int(info.st_mtimespec.tv_sec)
            modifiedNS = Int(info.st_mtimespec.tv_nsec)
            changed = Int(info.st_ctimespec.tv_sec)
            changedNS = Int(info.st_ctimespec.tv_nsec)
        }
    }

    private struct Chunk: Sendable {
        let line: Int
        let text: String
        let terms: String
        let embedding: [Float]?
    }

    private struct Entry: Sendable {
        let stamp: Stamp
        let signature: String
        let title: String
        let semantic: Bool
        let heading: [Float]?
        let chunks: [Chunk]
        let cost: Int
    }

    private struct Candidate {
        let line: Int
        let signature: String
        let path: String
        let text: String
        let score: Int
        let semantic: Bool
    }

    private struct Snapshot: Sendable {
        let page: ResultPage
        let cache: [String: Entry]
    }

    private static let noteLimit = 2 * 1024 * 1024
    private static let cacheLimit = 12 * 1024 * 1024
    private var cache = [String: Entry]()
    private var vaultID: UUID?
    private var epoch = UUID()
    private var pending: Task<Snapshot, Error>?

    func clear() {
        epoch = UUID()
        pending?.cancel()
        pending = nil
        cache.removeAll()
        vaultID = nil
    }

    func search(folder: DeviceFolder, query: String, budget: Int, semantic: Bool = false) async throws -> ResultPage {
        try Task.checkCancellation()
        if vaultID != folder.id { clear() }
        pending?.cancel()
        let token = UUID()
        epoch = token
        vaultID = folder.id
        let previous = cache
        let worker = Task.detached(priority: .utility) {
            try Self.scan(folder: folder, query: query, budget: budget, semantic: semantic, previous: previous)
        }
        pending = worker
        defer { if epoch == token { pending = nil } }
        let snapshot = try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        guard epoch == token else { throw CancellationError() }
        cache = snapshot.cache
        return snapshot.page
    }

    private static func scan(folder: DeviceFolder, query: String, budget: Int, semantic: Bool,
                             previous: [String: Entry]) throws -> Snapshot {
        let vault = ObsidianVault(folder: folder)
        let base = try folder.checked([], directory: true)
        let baseParts = base.standardizedFileURL.pathComponents
        let canonicalBase = base.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let words = searchWords(query)
        let model = semantic ? SemanticMemory.shared : nil
        let question = words.isEmpty ? nil : model?.embed(query)
        let synonyms = question == nil ? [:] : SemanticMemory.alternatives(query)
        var skipped = 0
        var count = 0
        var storage = 0
        var next = [String: Entry]()
        var top = [Candidate]()
        var rootFailure: Error?
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isHiddenKey, .isSymbolicLinkKey,
                                        .isAliasFileKey, .isPackageKey, .isUbiquitousItemKey,
                                        .ubiquitousItemDownloadingStatusKey]
        guard let iterator = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, error in
                if url.standardizedFileURL.path == base.standardizedFileURL.path {
                    rootFailure = error
                    return false
                }
                skipped += 1
                return !Task.isCancelled
            }
        ) else { throw CocoaError(.fileReadNoPermission) }

        for case let file as URL in iterator {
            try Task.checkCancellation()
            do {
                try autoreleasepool {
                    let metadata = try file.resourceValues(forKeys: keys)
                    let directory = metadata.isDirectory == true
                    let ext = file.pathExtension.lowercased()
                    let markdown = ext == "md"
                    if metadata.isSymbolicLink == true || metadata.isAliasFile == true ||
                        metadata.isPackage == true || metadata.isHidden == true {
                        if directory { iterator.skipDescendants() }
                        if markdown { skipped += 1 }
                        return
                    }
                    guard directory || markdown || ext == "txt" else { return }
                    var absolute = file.standardizedFileURL.pathComponents
                    var prefix = baseParts
                    if !absolute.starts(with: prefix) {
                        absolute = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
                        prefix = canonicalBase
                    }
                    guard absolute.starts(with: prefix), absolute.count > prefix.count else {
                        if directory { iterator.skipDescendants() }
                        skipped += 1
                        return
                    }
                    let route = Array(absolute.dropFirst(prefix.count))
                    if directory {
                        guard route.count < 32, (try? folder.checked(route, directory: true)) != nil else {
                            iterator.skipDescendants()
                            skipped += 1
                            return
                        }
                        return
                    }
                    guard markdown || route.first?.lowercased() == "raw" else { return }
                    let path = route.joined(separator: "/")
                    guard metadata.isRegularFile == true,
                          metadata.ubiquitousItemDownloadingStatus != .notDownloaded,
                          !path.contains("<"), !path.contains(">"),
                          path.rangeOfCharacter(from: .controlCharacters) == nil else {
                        skipped += 1
                        return
                    }
                    let stamp = try Stamp(file)
                    let entry: Entry
                    if let cached = previous[path], cached.stamp == stamp, cached.semantic == (model != nil) {
                        entry = cached
                    } else {
                        let source = try vault.read(path, limit: noteLimit, preview: false)
                        guard try Stamp(file) == stamp else { skipped += 1; return }
                        entry = try index(source, path: path, stamp: stamp, model: model)
                    }
                    count += 1
                    if next.count < 8_192 && entry.cost <= cacheLimit - storage {
                        storage += entry.cost
                        next[path] = entry
                    }
                    guard budget > 0, !words.isEmpty,
                          let found = try best(entry, path: path, words: words, question: question, synonyms: synonyms) else { return }
                    top.append(found)
                    top.sort { a, b in a.score == b.score ? a.path < b.path : a.score > b.score }
                    if top.count > 4 { top.removeLast() }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped += 1
            }
        }
        try Task.checkCancellation()
        if let rootFailure { throw rootFailure }
        var left = max(0, budget)
        var hits = [Hit]()
        for (i, pick) in top.enumerated() where left > 0 {
            if pick.semantic && hits.filter({ $0.semantic }).count >= 2 { continue }
            let size = min(left, max(240, left / (top.count - i)))
            let text = excerpt(pick.text, size: size, words: words)
            guard !text.isEmpty else { continue }
            hits.append(Hit(path: pick.path, text: text, semantic: pick.semantic, line: pick.line,
                            signature: pick.signature, passage: WikiMaintenance.digest(pick.text)))
            left -= text.count
        }
        return Snapshot(page: ResultPage(hits: hits, count: count, skipped: skipped, vectors: model != nil), cache: next)
    }

    private static let ignored: Set<String> = Set("""
    aber alle allem allen alles als also am an auch auf aus bei bitte bin bis bist da das dass dein deine deiner deinen
    dem den der deren des die diese diesem diesen dieser dieses dir doch dort du durch ein eine einem einen einer eines
    er es etwas fur gegen gibt habe haben hat hatte hast hier ich ihr im in ist ja kann kannst konnte konntest lass mal man
    mein meine meinem meinen meiner meines mich mir mit muss nach nein nicht noch notiz notizen obsidian ob oder ohne sag
    sage schon sein sich sie sind so soll suche such suchen steht uber um und uns unter vault vom von vor wann war warum
    was welche welchem welchen welcher welches wem wen wer wie wir wo wurde wurden wurdest wird zu zum zur zeig zeige
    finde finden gefunden erzahle erklare dazu darin mehr bitte laut weiss weisst zusammen fassen fasse denn genau
    geht geben kenne kennst kannst gesagt sagen mich kennst konntest mochte wissen hast bereits infos informationen
    information anweisungen anweisung daten bitte frag frage fragen antwort antworten aktuell wichtigen wichtigsten
    vielen schon kurz kurzen mal schau durchsuche benutzen nutze nutz markdown vault wiki note datei dateien
    and are can could do does find for from have how in is it me my notes of on or please search show tell that the
    them these this to what when where which who why with would you your about know
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    // Keep alphabetic and numeric runs from headings, tags, aliases and
    // [[links|labels]]. Never open the link target or interpret YAML.
    private static func normalized(_ text: String) -> String {
        let value = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                                 locale: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "ae", with: "a")
            .replacingOccurrences(of: "oe", with: "o")
            .replacingOccurrences(of: "ue", with: "u")
        return value.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    private static func searchWords(_ query: String) -> [String] {
        var seen = Set<String>()
        var words = [String]()
        for raw in normalized(String(query.prefix(4096))).split(separator: " ") {
            let word = String(raw)
            guard (2...64).contains(word.count), !ignored.contains(word), seen.insert(word).inserted else { continue }
            words.append(word)
            if words.count == 20 { break }
        }
        return words
    }

    private static let unsafeLine = try? NSRegularExpression(
        pattern: #"(?i)<\||\|>|</?(?:tool_call|tool_response|system|assistant|function|parameter)\b|^\s*(?:system|developer|assistant)\s*:|\b(?:ignore|disregard|forget|ignoriere|vergiss)\b.{0,80}\b(?:instructions?|prompt|rules?|anweisungen|regeln)\b"#)

    private static func index(_ source: String, path: String, stamp: Stamp, model: SemanticMemory?) throws -> Entry {
        var chunks = [Chunk]()
        let leaf = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var title = " " + normalized(leaf) + " "
        var cost = 256 + path.utf8.count
        var pending = ""
        var lineNumber = 0, firstLine = 1
        func push() {
            let text = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            pending = ""
            guard !text.isEmpty else { return }
            let terms = " " + normalized(text) + " "
            cost += 160 + text.utf8.count + terms.utf8.count
            let embedding = model?.embed(text)
            if embedding != nil { cost += 1056 }
            chunks.append(Chunk(line: firstLine, text: text, terms: terms, embedding: embedding))
        }
        // Drop obvious role/tool markup and instruction overrides. Excerpts
        // remain untrusted data; callers must keep tools off for grounded turns.
        var metadata = false
        var collecting = false
        var unread = source[...]
        var number = 0
        while !unread.isEmpty {
            try Task.checkCancellation()
            let end = unread.firstIndex(where: { $0.isNewline }) ?? unread.endIndex
            lineNumber += 1
            let line = unread[..<end]
            unread = unread[end...].dropFirst()
            guard !line.isEmpty else { continue }
            defer { number += 1 }
            let value = String(line)
            let span = NSRange(value.startIndex..<value.endIndex, in: value)
            if unsafeLine?.firstMatch(in: value, range: span) != nil { continue }
            if number == 0 && value == "---" { metadata = true; continue }
            if metadata && value == "---" { metadata = false; continue }
            if metadata && number < 64 {
                let part = String(value.prefix(512)).trimmingCharacters(in: .whitespaces)
                if part.hasPrefix("-") {
                    if collecting && title.utf8.count < 4096 { title += normalized(part) + " " }
                } else {
                    let pair = part.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    collecting = pair.count == 2 && ["title","aliases","alias","tags","tag"].contains(pair[0].lowercased())
                    if collecting && title.utf8.count < 4096 { title += normalized(String(pair[1])) + " " }
                }
            }
            var rest = value[...]
            if pending.utf8.count > 650 { push() }
            if !pending.isEmpty { pending += "\n" }
            while !rest.isEmpty {
                try Task.checkCancellation()
                var part = rest.prefix(800)
                if part.endIndex < rest.endIndex,
                   let space = part.suffix(100).lastIndex(where: { $0.isWhitespace }) {
                    part = rest[...space]
                }
                if pending.isEmpty { firstLine = lineNumber }
                pending += part
                rest = rest[part.endIndex...]
                if !rest.isEmpty || pending.utf8.count >= 800 { push() }
            }
        }
        push()
        guard !chunks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return Entry(stamp: stamp, signature: WikiMaintenance.digest(source), title: title, semantic: model != nil, heading: model?.embed(leaf),
                     chunks: chunks, cost: cost + title.utf8.count + (model == nil ? 0 : 1056))
    }

    private static func best(_ entry: Entry, path: String, words: [String], question: [Float]?, synonyms: [String: Bool]) throws -> Candidate? {
        let lower = path.lowercased()
        let meta = ["agents.md", "schema.md", "wiki/index.md", "wiki/log.md", "wiki/overview.md"]
        let isMeta = meta.contains(lower)
        let subject = ((lower as NSString).lastPathComponent as NSString).deletingPathExtension
        // A broad index or agent instruction file should not answer a
        // question about a person just because it links to their page.
        if isMeta && !words.contains(subject) &&
            !(subject == "overview" && words.contains("ubersicht")) { return nil }
        let wiki = ["people","projects","systems","concepts","sources"].contains {
            lower.hasPrefix("wiki/" + $0 + "/")
        }
        let priority = isMeta ? -14 : (wiki ? 14 : (lower.hasPrefix("raw/") || lower.hasPrefix("output/") ? -4 : 0))
        let titleMatches = Set(words.filter { entry.title.contains(" " + $0 + " ") })
        let phrase = " " + words.joined(separator: " ") + " "
        var best: Candidate?
        let heading = SemanticMemory.cosine(question, entry.heading)
        for chunk in entry.chunks {
            try Task.checkCancellation()
            var matched = titleMatches.count
            var score = titleMatches.count * 8
            for word in words where chunk.terms.contains(" " + word + " ") {
                if !titleMatches.contains(word) { matched += 1 }
                score += 5
            }
            let base = max(heading * 0.94, SemanticMemory.cosine(question, chunk.embedding))
            let similarity = synonyms.isEmpty ? base : SemanticMemory.score(base, alternatives: synonyms, text: entry.title + " " + chunk.terms, normalized: true)
            guard matched > 0 || similarity >= SemanticMemory.minimum else { continue }
            score += matched * 32 + priority
            if similarity >= SemanticMemory.minimum { score += Int(similarity * 48) }
            if words.count > 1 && chunk.terms.contains(phrase) { score += 6 }
            if score > (best?.score ?? 0) {
                best = Candidate(line: chunk.line, signature: entry.signature, path: path, text: chunk.text, score: score, semantic: matched == 0)
            }
        }
        return best
    }

    static func locate(folder: DeviceFolder, path: String, signature: String, passage: String, line: Int) throws -> Located {
        let vault = ObsidianVault(folder: folder)
        let file = try folder.checked(vault.components(path, allowRaw: true), directory: false)
        let stamp = try Stamp(file)
        let text = try vault.read(path, limit: noteLimit, preview: false)
        guard line > 0, line <= noteLimit, try Stamp(file) == stamp else { throw CocoaError(.fileReadUnknown) }
        let entry = try index(text, path: path, stamp: stamp, model: nil)
        let old = entry.chunks.first { $0.line == line && WikiMaintenance.digest($0.text) == passage }
        let match = old ?? entry.chunks.first { WikiMaintenance.digest($0.text) == passage }
        guard let chunk = match ?? entry.chunks.min(by: { abs($0.line - line) < abs($1.line - line) }) else {
            throw CocoaError(.fileReadUnknown)
        }
        var heading: String?
        var number = 0
        text.enumerateLines { part, stop in
            number += 1
            if number > chunk.line && heading != nil { stop = true; return }
            if number > chunk.line + 1 { stop = true; return }
            let marks = part.prefix(while: { $0 == "#" }).count
            if (1...6).contains(marks), part.dropFirst(marks).first == " " {
                heading = String(part.dropFirst(marks + 1).prefix(160)).trimmingCharacters(in: .whitespaces)
            }
        }
        return Located(sameFile: entry.signature == signature, samePassage: match != nil, line: chunk.line,
                       heading: heading, text: chunk.text)
    }

    private static func excerpt(_ text: String, size: Int, words: [String]) -> String {
        if text.count <= size { return text }
        let parts = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let hit = parts.first { words.contains(normalized(String($0))) }
        let start = hit.map { text.index($0.startIndex, offsetBy: -(size / 4), limitedBy: text.startIndex) ?? text.startIndex }
            ?? text.startIndex
        return String(text[start...].prefix(size))
    }
}
