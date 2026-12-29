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

    private func components(_ path: String) throws -> [String] {
        guard path.utf8.count <= 8192, path.lowercased().hasSuffix(".md") else { throw Issue.path }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...32).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("\\") &&
                  $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { throw Issue.path }
        return parts
    }

    /// Keep a descriptor for each parent while opening the next component.
    /// An alias, symlink or a swapped directory cannot redirect a final open.
    private func directory(_ parts: [String]) throws -> FileHandle {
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

    private func note(_ parts: [String], create: Bool) throws -> FileHandle {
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
        let parts = try components(path)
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
                while data.count <= Self.readLimit {
                    try Task.checkCancellation()
                    guard let chunk = try handle.read(upToCount: Self.readLimit + 1 - data.count), !chunk.isEmpty else { break }
                    data.append(chunk)
                }
                let truncated = data.count > Self.readLimit
                if truncated { data.removeLast() }
                guard !data.contains(0) else { throw Issue.invalid }
                // A UTF-8 scalar can straddle the preview boundary by 1–3 bytes.
                for drop in 0...(truncated ? 3 : 0) {
                    if var text = String(data: data.dropLast(drop), encoding: .utf8) {
                        if text.first == "\u{FEFF}" { text.removeFirst() }
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Issue.invalid }
                        if truncated { text += "\n\n[Auszug auf 120.000 Bytes gekürzt]" }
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
    func openURL(_ path: String) -> URL? {
        guard let parts = try? components(path), (try? folder.checked(parts, directory: false)) != nil else { return nil }
        // A filesystem URL can expose a decomposed name, e.g. A + combining
        // diaeresis. Normalize only the URI, after validating the original file.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String? {
            text.precomposedStringWithCanonicalMapping.addingPercentEncoding(withAllowedCharacters: allowed)
        }
        guard let name = encode(folder.root.lastPathComponent), !name.isEmpty, let file = encode(path) else { return nil }
        return URL(string: "obsidian://open?vault=\(name)&file=\(file)")
    }
}
