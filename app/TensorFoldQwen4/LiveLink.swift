import Foundation

struct LiveCallback {
    enum Reply: Equatable { case ok(String), cancel, failed(String) }
    let id = UUID()
    private let created = Date()

    func url(for step: LiveInstruction) -> URL? {
        guard step.kind == .kurzbefehl, let initial = step.destination,
              var c = URLComponents(url:initial,resolvingAgainstBaseURL:false) else { return nil }
        c.host = "x-callback-url"
        c.path = "/run-shortcut"
        var fields = c.queryItems ?? []
        for state in ["success","cancel","error"] {
            fields.append(URLQueryItem(name:"x-"+state,value:"tensorfold://shortcut/\(id.uuidString)/\(state)"))
        }
        c.queryItems = fields
        let query = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        c.percentEncodedQuery = query
        return c.url
    }

    func read(_ url: URL, now: Date = Date()) -> Reply? {
        guard (0...600).contains(now.timeIntervalSince(created)), url.absoluteString.utf8.count <= 32000,
              let c = URLComponents(url:url,resolvingAgainstBaseURL:false),
              c.scheme == "tensorfold", c.host == "shortcut", c.user == nil, c.password == nil, c.fragment == nil, c.port == nil,
              c.path.hasPrefix("/\(id.uuidString)/") else { return nil }
        let fields = c.queryItems ?? []
        guard Set(fields.map(\.name)).count == fields.count else { return nil }
        func field(_ key: String) -> String {
            String((fields.first { $0.name == key }?.value ?? "").prefix(1800))
                .replacingOccurrences(of:#"[\p{Cf}\p{Cc}]"#,with:" ",options:.regularExpression)
        }
        switch c.path {
        case "/\(id.uuidString)/success": return .ok(field("result"))
        case "/\(id.uuidString)/error": return .failed(field("errorMessage"))
        case "/\(id.uuidString)/cancel": return .cancel
        default: return nil
        }
    }
}

struct LiveRoutine: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let commands: String
    init(name: String, commands: String) throws {
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...54).contains(title.count), !title.contains(where:\.isNewline) else {
            throw LiveInstruction.Problem("Gib der Routine einen kurzen, eindeutigen Namen.")
        }
        self.id = UUID()
        self.name = title
        self.commands = try LiveInstruction.parse(commands).map(\.line).joined(separator:"\n")
    }

    static func suggest(_ signals: [String]) -> String {
        var lines: [String] = []
        for item in signals {
            let action: String
            switch item {
            case "Kalender": action = "Termin Treffen"
            case "Erinnerungen": action = "Erinnerung Aufgabe prüfen"
            case "Karten": action = "Route Ziel eintragen"
            case "Safari": action = "Suche Suchbegriff eintragen"
            case "Kurzbefehle": action = "Kurzbefehl Namen eintragen"
            case "Notizen": action = "Teilen Notiz eintragen"
            case "Mail": action = "Mail Betreff eintragen"
            case "Nachrichten": action = "Nachricht Text eintragen"
            default: continue
            }
            if !lines.contains(action) { lines.append(action) }
        }
        return lines.prefix(8).joined(separator:"\n")
    }
}

#if os(iOS)
struct LiveLibrary {
    private static let store = URL.applicationSupportDirectory.appendingPathComponent("PhoneRoutines.json")
    static func read() throws -> [LiveRoutine] {
        guard FileManager.default.fileExists(atPath:store.path) else { return [] }
        return try JSONDecoder().decode([LiveRoutine].self,from:Data(contentsOf:store))
    }
    static func save(_ items: [LiveRoutine]) throws {
        guard items.count <= 50, Set(items.map { $0.name.lowercased() }).count == items.count else {
            throw LiveInstruction.Problem("Bis zu 50 Routinen mit jeweils eigenem Namen sind möglich.")
        }
        try FileManager.default.createDirectory(at:store.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(items).write(to:store,options:[.atomic,.completeFileProtection])
        var file = store
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? file.setResourceValues(flags)
    }
}
#endif
