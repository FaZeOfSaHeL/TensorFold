import Foundation

struct ChatCommand {
    let name: String
    let argument: String

    static func parse(_ text: String) -> Self? {
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard start.hasPrefix("/") else { return nil }
        let parts = start.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        let key = String(parts[0]).lowercased()
        guard ["/merke", "/erinnere", "/web", "/deep", "/wissen", "/diagramm", "/compact", "/hilfe", "/aufgaben", "/python", "/notiz", "/obsidian", "/projekte", "/tag", "/woche"].contains(key) else { return nil }
        return Self(name: key, argument: parts.count == 2 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : "")
    }

    var reminder: (delay: TimeInterval, body: String)? {
        let pair = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard name == "/erinnere", pair.count == 2, let unit = pair[0].lowercased().last,
              let count = Int(pair[0].dropLast()), (1...43200).contains(count) else { return nil }
        let scale: Int
        switch unit {
        case "m": scale = 60
        case "h": scale = 3600
        case "d": scale = 86400
        default: return nil
        }
        let text = String(pair[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 250, count * scale <= 2592000 else { return nil }
        return (TimeInterval(count * scale), text)
    }

    static func suggestion(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (14...180).contains(trimmed.count), !trimmed.contains("?"), !trimmed.contains("\n"),
              !trimmed.contains("@"), !trimmed.contains("://") else { return nil }
        let normalized = trimmed.lowercased()
        guard !["passwort", "token", "api-key", "geheim", "pin ", "kennwort", "schlüssel"].contains(where: { normalized.contains($0) }),
              ["mein projekt heißt ", "ich nutze bevorzugt ", "ich arbeite als ", "ich programmiere in ", "ich programmiere mit ", "ich bevorzuge ", "ich mag es, wenn "].contains(where: { normalized.hasPrefix($0) })
        else { return nil }
        return trimmed
    }
}

/// A stale button action must never append a second copy or overwrite a restored draft.
enum ChatStarter {
    static func insert(_ template: String, into draft: String, hasMessages: Bool) -> String? {
        guard !hasMessages, draft.isEmpty, !template.isEmpty else { return nil }
        return template
    }
}
