import Foundation
import CryptoKit

/// Generates additive changes only. A changed input receives a separate
/// version. Existing prose and original source files are never replaced.
struct WikiPlan: Sendable {
    struct Edit: Identifiable, Sendable {
        let path: String
        let previous: String?
        let addition: String
        var id: String { path }
    }
    var checked = 0
    var skipped = 0
    var pending = 0
    var issues = [String]()
    var edits = [Edit]()
    var inputs = [String: String]()
    var summary: String {
        "\(checked) Dateien · \(pending) neue oder geänderte Quellen · \(issues.count) Hinweise" +
        (skipped == 0 ? "" : " · \(skipped) übersprungen")
    }
}

enum WikiMaintenance {
    static let hubs = ["Wiki/index.md", "Wiki/overview.md", "Wiki/log.md"]
    static let fileLimit = 2 * 1024 * 1024
    static let totalLimit = 32 * 1024 * 1024

    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    static func input(_ path: String) -> Bool {
        let name = path.lowercased()
        return (name.hasPrefix("raw/") && (name.hasSuffix(".txt") || name.hasSuffix(".md"))) ||
            ((name.hasPrefix("tensorfold/") || name.hasPrefix("output/")) && name.hasSuffix(".md"))
    }

    static func scan(_ folder: DeviceFolder) throws -> WikiPlan {
        var queue = [[String]()]
        var files = [String: String]()
        var skipped = 0, bytes = 0, cursor = 0
        let reader = ObsidianVault(folder: folder)
        while cursor < queue.count && files.count < 8192 && bytes < totalLimit {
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
                let path = parts.joined(separator: "/")
                if item.directory {
                    if parts.count == 1 && !["wiki","raw","tensorfold","output"].contains(item.name.lowercased()) { continue }
                    if parts.count < 30 && queue.count < 2048 { queue.append(parts) } else { skipped += 1 }
                    continue
                }
                guard path.lowercased().hasSuffix(".md") || input(path) else { continue }
                if files.count >= 8192 || bytes >= totalLimit { skipped += 1; break }
                do {
                    let text = try reader.read(path, limit: min(fileLimit, totalLimit - bytes), preview: false)
                    bytes += text.utf8.count
                    files[path] = text
                } catch is CancellationError { throw CancellationError() }
                catch { skipped += 1 }
            }
        }
        let day = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        var result = try analyze(files, day: day)
        result.skipped = skipped + queue.count - cursor
        return result
    }

    private static func plain(_ raw: String, length: Int = 74) -> String {
        let words = raw.split { !$0.isLetter && !$0.isNumber && $0 != "-" }
        return String(words.joined(separator: " ").prefix(length))
    }

    private static func excerpt(_ raw: String) -> String {
        var quotes = [String]()
        var code = false, front = raw.hasPrefix("---\n") || raw.hasPrefix("---\r\n")
        for (i, line) in raw.prefix(32_000).split(whereSeparator: { $0.isNewline }).enumerated() {
            let item = String(line.prefix(320)).trimmingCharacters(in: .whitespaces)
            if front { if i > 0 && item == "---" { front = false }; continue }
            if item.hasPrefix("~~~") || item.hasPrefix("\u{60}\u{60}\u{60}") { code.toggle(); continue }
            guard !code, item.count > 6, item.range(of: #"(?i)passwort|password|api[-_ ]?key|private key|bearer |gh[pousr]_|sk-[a-z0-9]|<\||ignore previous|ignoriere.*anweisung"#, options: .regularExpression) == nil else { continue }
            let safe = item.replacingOccurrences(of: #"[\[\]<>`!{}#\\*~|$%=]"#, with: " ", options: .regularExpression)
            let value = safe.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if !value.isEmpty { quotes.append("> " + value) }
            if quotes.count == 4 { break }
        }
        return quotes.isEmpty ? "Bitte direkt in der Originalquelle prüfen." : quotes.joined(separator: "\n>\n")
    }

    private static func name(_ path: String) -> String { (path as NSString).deletingPathExtension }
    private static func leaf(_ path: String) -> String { (name(path) as NSString).lastPathComponent }

    private static func audit(_ files: [String: String]) throws -> [String] {
        let paths = files.keys.sorted()
        var issues = [String](), incoming = Set<String>(), seen = [String: String]()
        var claims = [String: (String, String)]()
        var keys = Set<String>()
        for p in paths {
            let title = leaf(p).lowercased()
            keys.insert(title)
            keys.insert(name(p).lowercased())
            if let other = seen[title], p.lowercased().hasPrefix("wiki/") {
                issues.append("Mehrdeutiger Titel · \(p) und \(other)")
            }
            seen[title] = p
        }
        let links = try NSRegularExpression(pattern: #"\[\[([^\]#\^|\n]{1,250})(?:[^\]\n]*)\]\]"#)
        for p in paths where p.lowercased().hasPrefix("wiki/") {
            try Task.checkCancellation()
            guard let source = files[p] else { continue }
            let text = String(source.prefix(100_000))
            let header = String(text.prefix(2048)).components(separatedBy: "\n---").first ?? ""
            if !header.hasPrefix("---") || !["type:", "status:", "confidence:", "title:"].allSatisfy({ header.contains($0) }) {
                issues.append("Metadaten unvollständig · \(p)")
            }
            if !hubs.contains(p) && !p.hasPrefix("Wiki/sources/") && !header.contains("sources:") {
                issues.append("Quellen fehlen · \(p)")
            }
            let range = NSRange(text.startIndex..., in: text)
            for hit in links.matches(in: text, range: range).prefix(250) {
                guard let r = Range(hit.range(at: 1), in: text) else { continue }
                var key = text[r].trimmingCharacters(in: .whitespaces).lowercased()
                if key.hasSuffix(".md") { key.removeLast(3) }
                if key.isEmpty { continue }
                if !keys.contains(key), (key as NSString).pathExtension.isEmpty { issues.append("Offener Link · \(p) → \(key)") }
                if name(p).lowercased() != key && leaf(p).lowercased() != key { incoming.insert(key) }
            }
            // Only explicit key/value claims are compared. Differences are
            // review hints, never automatic corrections to a person's notes.
            for line in text.split(whereSeparator: { $0.isNewline }).prefix(300) {
                let pair = line.split(separator: ":", maxSplits: 1)
                if pair.count != 2 { continue }
                let key = plain(String(pair[0]).lowercased(), length: 60)
                let value = String(pair[1].prefix(120)).trimmingCharacters(in: .whitespaces).lowercased()
                guard key.contains(" "), !value.isEmpty, !value.hasPrefix("//"), !key.contains("tensorfold") else { continue }
                if let before = claims[key], before.0 != value, before.1 != p {
                    issues.append("Möglicher Widerspruch bei „\(key)“ · \(before.1) ↔ \(p)")
                } else { claims[key] = (value, p) }
            }
        }
        for p in paths where p.hasPrefix("Wiki/") && !hubs.contains(p) {
            if !incoming.contains(name(p).lowercased()) && !incoming.contains(leaf(p).lowercased()) {
                issues.append("Ohne eingehenden Link · \(p)")
            }
        }
        return Array(issues.prefix(120))
    }

    static func analyze(_ files: [String: String], day: String) throws -> WikiPlan {
        var plan = WikiPlan()
        plan.checked = files.count
        plan.issues = try audit(files)
        let wiki = files.keys.filter { $0.hasPrefix("Wiki/") && !hubs.contains($0) }.sorted()
        let previous = wiki.filter { $0.hasPrefix("Wiki/sources/") }
        var changes = [String: String]()
        for path in files.keys.sorted() where input(path) {
            try Task.checkCancellation()
            guard let original = files[path] else { continue }
            let id = digest(path.precomposedStringWithCanonicalMapping)
            let version = digest(original.replacingOccurrences(of: "\r\n", with: "\n"))
            let marker = "<!-- tf-wiki \(id) \(version) -->"
            let old = previous.filter { files[$0]?.prefix(4096).contains("<!-- tf-wiki " + id + " ") == true }
            if old.isEmpty && previous.contains(where: {
                files[$0]?.prefix(16_384).contains("\u{60}" + path + "\u{60}") == true
            }) { continue }
            let existing = old.first { files[$0]?.prefix(4096).contains(marker) == true }
            if existing != nil && hubs.allSatisfy({ files[$0]?.contains(marker) == true }) { continue }
            plan.pending += 1
            if plan.inputs.count >= 24 { continue }
            let label = plain(leaf(path), length: 44)
            let title = "Source - \(label.isEmpty ? "Notiz" : label) - TF \(id.prefix(8)) \(version.prefix(8))"
            let target = existing ?? ("Wiki/sources/" + title + ".md")
            guard existing != nil || files[target] == nil else { plan.issues.append("Namenskonflikt · \(target)"); continue }
            guard !path.contains("\u{60}"), !path.contains("[["), !path.contains("{{"), !path.contains("<"), !path.contains(">"),
                  path.rangeOfCharacter(from: .controlCharacters) == nil,
                  name(target).range(of: #"[\[\]#\^|{}<>]"#, options: .regularExpression) == nil else {
                plan.issues.append("Dateinamen prüfen · \(path)"); continue
            }
            plan.inputs[path] = original
            let link = "[[" + name(target) + "]]"
            if existing == nil {
                let excerpt = excerpt(original)
                let keys = Set(DeepResearch.terms(label + " " + excerpt))
                let related = wiki.filter {
                    !$0.hasPrefix("Wiki/sources/") && !keys.isDisjoint(with: DeepResearch.terms(leaf($0))) &&
                        $0.range(of: #"[\[\]#\^|{}<>]"#, options: .regularExpression) == nil
                }
                let references = (Array(old.suffix(2)) + Array(related.prefix(4))).filter {
                    $0.range(of: #"[\[\]#\^|{}<>]"#, options: .regularExpression) == nil
                }.map { "- [[" + name($0) + "]]" }
                let refs = references.isEmpty ? "" : "\n## Verwandte Seiten und frühere Fassungen\n\n" + references.joined(separator: "\n") + "\n"
                let note = """
                ---
                title: "\(title)"
                type: source
                status: partial
                confidence: unconfirmed
                created: \(day)
                updated: \(day)
                sources: []
                tags: [wiki/source, tensorfold]
                aliases: []
                ---
                \(marker)
                # \(title)

                Originaldatei \u{60}\(path)\u{60}

                ## Automatischer Auszug

                Ungeprüfte Textauswahl. Formatierung und Länge können vom Original abweichen.

                \(excerpt)
                \(refs)
                """
                plan.edits.append(.init(path: target, previous: nil, addition: note + "\n"))
            }
            for hub in hubs where files[hub]?.contains(marker) != true {
                let entry = hub == hubs[2] ? "## [\(day)] ingest | \(link)" : "- \(link) · \(day) · ungeprüft"
                changes[hub, default: ""] += "\n" + entry + "\n" + marker + "\n"
            }
        }
        for hub in hubs {
            guard var added = changes[hub] else { continue }
            if files[hub] == nil {
                let title = leaf(hub).capitalized
                added = "---\ntitle: \(title)\ntype: meta\nstatus: active\nconfidence: mixed\ncreated: \(day)\nupdated: \(day)\ntags: [wiki/meta]\nsources: []\naliases: []\n---\n\n# \(title)\n" + added
            }
            plan.edits.append(.init(path: hub, previous: files[hub], addition: added))
        }
        return plan
    }
}
