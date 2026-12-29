import Foundation

struct LocalModelInfo: Identifiable {
    let id: String
    let name: String
    let path: URL
    let totalBytes: UInt64
    let fileCount: Int
    let hasVisionShard: Bool
    var isGGUF: Bool { path.pathExtension.lowercased() == "gguf" && !path.hasDirectoryPath }
}

/// Read-only preflight for TensorFold folders. The native engine still validates
/// the actual tensor layout and tokenizer when the selected model is opened.
enum ModelDiscovery {
    private static let fm = FileManager.default
    private static let partialSuffixes = [".part", ".partial", ".tmp", ".incomplete", ".download", ".crdownload", ".icloud"]

    private static func partial(_ name: String) -> Bool {
        let lower = name.lowercased()
        return partialSuffixes.contains { lower.hasSuffix($0) }
    }

    private static func isFolder(_ url: URL) -> Bool {
        guard url.isFileURL, let attrs = try? fm.attributesOfItem(atPath: url.path) else { return false }
        return (attrs[.type] as? FileAttributeType) == .typeDirectory
    }

    static let maxManifestBytes = 8 * 1024 * 1024

    static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 245 && !name.hasPrefix(".") &&
        !name.hasSuffix(".") && !partial(name) &&
        name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
        name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:%?#").union(.controlCharacters)) == nil
    }

    /// Validate every name and declared size before creating the first file.
    static func downloadSize(_ items: [(String, UInt64)]) throws -> UInt64 {
        guard (1...4096).contains(items.count) else { throw CocoaError(.fileReadTooLarge) }
        let limit: UInt64 = 512 * 1024 * 1024 * 1024
        var total: UInt64 = 0
        var seen = Set<String>()
        for (name, bytes) in items {
            guard validComponent(name), seen.insert(name.lowercased()).inserted else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            guard bytes <= limit - total else { throw CocoaError(.fileReadTooLarge) }
            total += bytes
        }
        return max(1, total)
    }

    /// attributesOfItem reports links themselves, including dangling links.
    private static func checkDestination(_ url: URL, type: FileAttributeType) throws {
        do {
            let attrs = try fm.attributesOfItem(atPath: url.path)
            guard (attrs[.type] as? FileAttributeType) == type else { throw CocoaError(.fileWriteNoPermission) }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return
        }
    }

    static func downloadDirectory(root: URL, name: String) throws -> URL {
        guard isFolder(root), validComponent(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try checkDestination(folder, type: .typeDirectory)
        if !isFolder(folder) { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
        guard isFolder(folder) else { throw CocoaError(.fileWriteNoPermission) }
        return folder
    }

    static func downloadTarget(in folder: URL, name: String) throws -> URL {
        guard validComponent(name), isFolder(folder), isFolder(folder.deletingLastPathComponent()) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let target = folder.appendingPathComponent(name, isDirectory: false)
        try checkDestination(target, type: .typeRegular)
        try checkDestination(target.appendingPathExtension("part"), type: .typeRegular)
        return target
    }

    /// Only Models/pack and Models/wrapper/pack are eligible. Relative names
    /// survive iOS container path changes and disambiguate identical leaf names.
    /// Single-file text models only. Native loader checks tensor compatibility.
    static func gguf(_ file: URL, name: String? = nil) -> LocalModelInfo? {
        guard file.isFileURL, file.pathExtension.lowercased() == "gguf",
              validComponent(file.lastPathComponent),
              !file.lastPathComponent.lowercased().contains("mmproj"),
              file.lastPathComponent.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: [.regularExpression, .caseInsensitive]) == nil,
              let attrs = try? fm.attributesOfItem(atPath: file.path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.uint64Value, size > 1024,
              let reader = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? reader.close() }
        guard let header = try? reader.read(upToCount: 24), header.count == 24,
              header.prefix(4) == Data("GGUF".utf8), [2,3].contains(header[4]),
              header[5..<8].allSatisfy({ $0 == 0 }), header[8..<16].contains(where: { $0 != 0 }) else { return nil }
        let title = name ?? file.lastPathComponent
        return LocalModelInfo(id: title, name: title, path: file, totalBytes: size, fileCount: 1, hasVisionShard: false)
    }

    static func scan(root: URL) throws -> [LocalModelInfo] {
        guard isFolder(root) else { throw CocoaError(.fileReadNoSuchFile) }
        var result: [LocalModelInfo] = []
        func visit(_ parent: URL, prefix: String) throws {
            let children = try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            for child in children {
                let leaf = child.lastPathComponent
                if let file = gguf(child, name: prefix + leaf) { result.append(file); continue }
                let folder = parent.appendingPathComponent(leaf, isDirectory: true)
                guard !partial(leaf), isFolder(folder) else { continue }
                let name = prefix + leaf
                if let info = inspect(folder: folder, name: name) { result.append(info) }
                if prefix.isEmpty { try? visit(folder, prefix: name + "/") }
            }
        }
        try visit(root, prefix: "")
        return result.sorted { $0.id < $1.id }
    }

    /// Caller holds security-scoped access for the entire inspection.
    static func inspect(folder: URL) -> LocalModelInfo? {
        gguf(folder) ?? inspect(folder: folder, name: folder.lastPathComponent)
    }

    private struct FitManifest: Decodable {
        struct Meta: Decodable {
            struct Shard: Decodable {
                let file: String
                let bytes: UInt64?
            }
            let shards: [Shard]
        }
        let meta: Meta
    }

    private struct WeightIndex: Decodable { let weight_map: [String: String] }

    private static func inspect(folder: URL, name: String) -> LocalModelInfo? {
        guard isFolder(folder), !partial(folder.lastPathComponent),
              let contents = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        var files: [String: UInt64] = [:]
        for url in contents {
            let file = url.lastPathComponent
            guard !partial(file), let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let type = attrs[.type] as? FileAttributeType, type != .typeSymbolicLink else { return nil }
            guard type == .typeRegular, !file.hasPrefix(".") else { continue }
            guard let size = (attrs[.size] as? NSNumber)?.uint64Value else { return nil }
            files[file] = size
        }
        func present(_ key: String) -> Bool { (files[key] ?? 0) > 0 }
        func metadata(_ key: String, maxBytes: UInt64) -> Data? {
            guard let size = files[key], size > 0, size <= maxBytes else { return nil }
            return try? Data(contentsOf: folder.appendingPathComponent(key), options: .mappedIfSafe)
        }
        guard present("tokenizer.json"),
              let data = metadata("config.json", maxBytes: 2 * 1024 * 1024),
              let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }

        let fit = files["fitq_manifest.json"] != nil
        if fit {
            guard files["model.fitq"] == nil,
                  let bytes = metadata("fitq_manifest.json", maxBytes: 64 * 1024 * 1024),
                  let index = try? JSONDecoder().decode(FitManifest.self, from: bytes),
                  !index.meta.shards.isEmpty else { return nil }
            for shard in index.meta.shards {
                guard present(shard.file) else { return nil }
                if let expected = shard.bytes, files[shard.file] != expected { return nil }
            }
        } else if files["model.safetensors.index.json"] != nil {
            guard let bytes = metadata("model.safetensors.index.json", maxBytes: 16 * 1024 * 1024),
                  let index = try? JSONDecoder().decode(WeightIndex.self, from: bytes),
                  !index.weight_map.isEmpty, index.weight_map.values.allSatisfy(present) else { return nil }
        } else {
            let candidates = files.keys.filter {
                ($0.hasSuffix(".safetensors") || $0.hasSuffix(".exl3") || $0 == "model.fitq") &&
                !$0.hasPrefix("vision") && !$0.hasPrefix("adapter") && !$0.hasPrefix("drafter")
            }
            guard !candidates.isEmpty, candidates.allSatisfy(present) else { return nil }
            // Some flat packs omit the index but encode the total in each filename.
            for key in candidates where key.contains("-of-") {
                let stem = (key as NSString).deletingPathExtension
                let parts = stem.split(separator: "-")
                guard parts.count >= 4, parts[parts.count - 2] == "of",
                      let count = Int(parts[parts.count - 1]), count > 0, count <= candidates.count,
                      let number = Int(parts[parts.count - 3]), (1...count).contains(number) else { return nil }
                let prefix = parts.dropLast(3).joined(separator: "-") + "-"
                let suffix = "-of-" + String(parts[parts.count - 1]) + "." + (key as NSString).pathExtension
                let width = parts[parts.count - 3].count
                guard width <= 12, (1...count).allSatisfy({
                    present(prefix + String(format: "%0*d", Int32(width), Int32($0)) + suffix)
                }) else { return nil }
            }
        }
        let vision = files.keys.contains { $0.hasPrefix("vision-") && $0.hasSuffix(".safetensors") && present($0) }
        return LocalModelInfo(id: name, name: name, path: folder, totalBytes: files.values.reduce(0, +),
                              fileCount: files.count, hasVisionShard: vision || (fit && config["vision_config"] is [String: Any]))
    }

    static func preferred(in models: [LocalModelInfo], lastName: String?) -> LocalModelInfo? {
        if let lastName, let last = models.first(where: { $0.name == lastName }) { return last }
        guard models.count > 1 else { return models.first }
        // Snapshot dates once. Equal timestamps always resolve to the same relative name.
        return models.map { model -> (item: LocalModelInfo, date: Date) in
            let attrs = try? fm.attributesOfItem(atPath: model.path.path)
            return (model, (attrs?[.modificationDate] as? Date) ?? .distantPast)
        }.min { lhs, rhs in
            lhs.date == rhs.date ? lhs.item.id < rhs.item.id : lhs.date > rhs.date
        }?.item
    }

    /// Recheck immediately before a user-requested delete. A wrapper, an external
    /// folder, or any folder containing other directories must never be removed.
    static func isRemovable(_ model: LocalModelInfo, root: URL) -> Bool {
        let parts = model.id.split(separator: "/", omittingEmptySubsequences: false)
        guard isFolder(root), model.id == model.name, (1...2).contains(parts.count) else { return false }
        if model.isGGUF {
            var parent = root
            for part in parts.dropLast() {
                guard validComponent(String(part)) else { return false }
                parent = parent.appendingPathComponent(String(part), isDirectory: true)
                guard isFolder(parent) else { return false }
            }
            guard let last = parts.last, validComponent(String(last)) else { return false }
            let target = parent.appendingPathComponent(String(last), isDirectory: false)
            return gguf(target) != nil && target.resolvingSymlinksInPath().standardizedFileURL.path == model.path.resolvingSymlinksInPath().standardizedFileURL.path
        }
        var path = root
        for part in parts {
            guard !part.isEmpty, !part.hasPrefix("."), !partial(String(part)) else { return false }
            path = path.appendingPathComponent(String(part), isDirectory: true)
            guard isFolder(path) else { return false }
        }
        // Darwin can expose /var and /private/var for the same sandbox.
        // Never allow a symlink as the target or accept a different directory.
        guard isFolder(model.path),
              path.resolvingSymlinksInPath().standardizedFileURL.path ==
                model.path.resolvingSymlinksInPath().standardizedFileURL.path,
              inspect(folder: path) != nil,
              let contents = try? fm.contentsOfDirectory(at: path, includingPropertiesForKeys: nil) else { return false }
        return contents.allSatisfy { url in
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.type] as? FileAttributeType) == .typeRegular
        }
    }
}
