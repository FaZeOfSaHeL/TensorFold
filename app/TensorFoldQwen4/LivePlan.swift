import Foundation

/// A proposal is data. No arbitrary URL schemes, scripts or background jobs.
struct LiveInstruction: Identifiable, Equatable {
    struct Problem: LocalizedError {
        let reason: String
        init(_ reason: String) { self.reason = reason }
        var errorDescription: String? { reason }
    }
    enum Kind: String, CaseIterable {
        case web, suche, finde, scrolle, karte, route, kurzbefehl, nachricht, mail
        case termin, erinnerung, kopiere, teilen, licht, einstellungen
        case helligkeit, akku, vorlesen, vibrieren, warte, prüfe
        var title: String {
            switch self {
            case .web: return "Webseite aufrufen"
            case .helligkeit: return "Helligkeit einstellen"
            case .akku: return "Gerätestatus prüfen"
            case .vorlesen: return "Text vorlesen"
            case .vibrieren: return "Spürbares Signal"
            case .warte: return "Kurze Pause"
            case .prüfe: return "Ergebnis abgleichen"
            case .suche: return "Mit DuckDuckGo suchen"
            case .finde: return "Text auf der Seite finden"
            case .scrolle: return "Seite scrollen"
            case .karte: return "Ort in Karten zeigen"
            case .route: return "Route in Karten öffnen"
            case .kurzbefehl: return "Apple-Kurzbefehl starten"
            case .nachricht: return "Nachricht entwerfen"
            case .mail: return "E-Mail entwerfen"
            case .termin: return "Kalenderentwurf öffnen"
            case .erinnerung: return "Erinnerung speichern"
            case .kopiere: return "In die Zwischenablage kopieren"
            case .teilen: return "Teilen-Menü öffnen"
            case .licht: return "Taschenlampe"
            case .einstellungen: return "TensorFold-Einstellungen in iOS"
            }
        }
        var icon: String {
            switch self {
            case .web, .suche: return "globe"
            case .helligkeit: return "sun.max"
            case .akku: return "battery.75percent"
            case .vorlesen: return "speaker.wave.2"
            case .vibrieren: return "waveform"
            case .warte: return "timer"
            case .prüfe: return "checkmark.seal"
            case .finde: return "magnifyingglass"
            case .scrolle: return "arrow.up.and.down"
            case .karte, .route: return "map"
            case .kurzbefehl: return "square.stack.3d.up"
            case .nachricht: return "message"
            case .mail: return "envelope"
            case .termin: return "calendar"
            case .erinnerung: return "checklist"
            case .kopiere: return "doc.on.clipboard"
            case .teilen: return "square.and.arrow.up"
            case .licht: return "flashlight.on.fill"
            case .einstellungen: return "gear"
            }
        }
        var example: String {
            switch self {
            case .web: return "Web https://www.apple.com/de/"
            case .helligkeit: return "Helligkeit 60"
            case .akku: return "Akku"
            case .vorlesen: return "Vorlesen Dein Plan ist bereit."
            case .vibrieren: return "Vibrieren"
            case .warte: return "Warte 3"
            case .prüfe: return "Prüfe Fertig"
            case .suche: return "Suche Sehenswürdigkeiten in Berlin"
            case .finde: return "Finde iPhone"
            case .scrolle: return "Scrolle runter"
            case .karte: return "Karte Berliner Dom"
            case .route: return "Route Berlin Hauptbahnhof"
            case .kurzbefehl: return "Kurzbefehl Feierabend"
            case .nachricht: return "Nachricht Ich bin gleich da."
            case .mail: return "Mail Rückfrage | Wann passt es dir?"
            case .termin: return "Termin Projektbesprechung"
            case .erinnerung: return "Erinnerung Einkaufsliste prüfen"
            case .kopiere: return "Kopiere Packliste"
            case .teilen: return "Teilen Mein Text"
            case .licht: return "Licht an"
            case .einstellungen: return "Einstellungen"
            }
        }
        var tool: String? {
            switch self {
            case .kurzbefehl: return "run_shortcut"
            case .erinnerung: return "create_reminder"
            case .kopiere: return "write_clipboard"
            default: return nil
            }
        }
        var external: Bool { [.kurzbefehl,.karte,.route,.einstellungen].contains(self) }
        var onPage: Bool { self == .finde || self == .scrolle }
    }
    let id: Int
    let kind: Kind
    let value: String
    let extra: String
    var line: String {
        [kind.rawValue.capitalized, value].filter { !$0.isEmpty }.joined(separator: " ") + (extra.isEmpty ? "" : " | " + extra)
    }

    static let instructions = """
    Du planst für TensorFold auf dem iPhone. Gib ausschließlich 1 bis 8 Anweisungen auf Deutsch aus, eine pro Zeile. Keine Aufzählung, Erklärungen oder Markdown. Erlaubte Zeilen:
    Web https://... (nur exakt vom Nutzer angegebene URL)
    Suche Suchtext
    Finde Wort (nach Web oder Suche)
    Scrolle runter oder Scrolle hoch (nach Web oder Suche)
    Karte Ort
    Route Ziel
    Kurzbefehl exakter Name | optionaler Eingabetext
    Nachricht Nachrichtentext
    Mail Betreff | Mailtext
    Termin Titel | optional JJJJ-MM-TT HH:mm
    Erinnerung Titel | optional JJJJ-MM-TT HH:mm
    Kopiere Text
    Teilen Text
    Licht an oder Licht aus
    Einstellungen (nur TensorFold)
    Helligkeit 10 bis 100 (eine Zahl)
    Akku (ohne Parameter)
    Vibrieren (ohne Parameter)
    Vorlesen Text
    Warte Sekunden (1 bis 30)
    Prüfe erwarteter Text (direkt nach Kurzbefehl, Akku oder Helligkeit)
    Nur gewünschte Aktionen. Erfinde keine Namen, Adressen oder Daten. Nachricht, Mail und Termin sind Entwürfe. Keine Empfänger, der Nutzer wählt sie selbst. Nie einen Kurzbefehl erfinden. Wenn eine Aufgabe so nicht möglich ist, antworte nur UNMÖGLICH.
    """
    static func dateText(_ date: Date) -> String { formatter().string(from: date) }
    static func date(_ text: String) -> Date? {
        let f = formatter()
        guard let value = f.date(from: text), f.string(from: value) == text else { return nil }
        return value
    }
    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm"
        f.isLenient = false
        return f
    }

    static func parse(_ raw: String, proposalFor request: String? = nil) throws -> [Self] {
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let lines = raw.components(separatedBy: .newlines).map(trim).filter { !$0.isEmpty }
        guard raw.utf8.count <= 10000, (1...8).contains(lines.count) else {
            throw Problem("Gib ein bis acht kurze Schritte mit je einer Zeile ein.")
        }
        var page = false
        var steps: [Self] = []
        for (index,line) in lines.enumerated() {
            let label = "Schritt \(index + 1)"
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard line.count <= 900, line.range(of: #"[\p{Cf}\p{Cc}]"#,options: .regularExpression) == nil,
                  let key = parts.first, let kind = Kind(rawValue: key.lowercased()) else {
                throw Problem("\(label) lässt sich nicht ausführen. Wähle eine passende Aktion aus der Liste.")
            }
            let parameter = parts.count == 2 ? trim(String(parts[1])) : ""
            let fields = parameter.components(separatedBy: "|").map(trim)
            let value = fields[0], extra = fields.count == 2 ? fields[1] : ""
            let canSplit = [Kind.termin,.erinnerung,.kurzbefehl,.mail].contains(kind)
            guard ([Kind.einstellungen,.akku,.vibrieren].contains(kind) ? value.isEmpty : !value.isEmpty),
                  fields.count == 1 || (canSplit && fields.count == 2 && !extra.isEmpty) else {
                throw Problem("\(label) ist unvollständig. Beispiel\n\(kind.example)")
            }
            if kind.onPage && !page { throw Problem("Öffne vor „\(kind.title)“ eine Webseite oder Suche.") }
            switch kind {
            case .helligkeit,.warte:
                guard let n = Int(value), (kind == .warte ? 1...30 : 10...100).contains(n) else {
                    throw Problem("Warte 1 bis 30 Sekunden oder wähle 10 bis 100 Prozent Helligkeit.")
                }
            case .prüfe:
                guard let last = steps.last, [Kind.kurzbefehl,.akku,.helligkeit].contains(last.kind), value.count <= 200 else {
                    throw Problem("Prüfe einen kurzen Text direkt nach Kurzbefehl, Akku oder Helligkeit.")
                }
            case .web:
                guard let c = URLComponents(string: value), c.scheme == "https", c.host?.contains(".") == true,
                      c.user == nil, c.password == nil, !value.contains(where: \.isWhitespace),
                      request?.contains(value) ?? true else { throw Problem("Gib die genaue HTTPS-Adresse selbst an.") }
                page = true
            case .suche: page = true
            case .licht, .scrolle:
                let options = kind == .licht ? ["an","aus"] : ["hoch","runter"]
                guard options.contains(value.lowercased()) else { throw Problem("Beispiel\n\(kind.example)") }
            case .kurzbefehl:
                guard value.count <= 100, request?.localizedCaseInsensitiveContains(value) ?? true else {
                    throw Problem("Gib den genauen Namen deines vorhandenen Kurzbefehls an.")
                }
            case .termin, .erinnerung:
                guard value.count <= 200, extra.isEmpty || date(extra) != nil else {
                    throw Problem("Nutze das lokale Datum mit Uhrzeit, etwa „Termin Treffen | 2027-01-15 14:30“.")
                }
            default: break
            }
            steps.append(Self(id: index, kind: kind, value: value, extra: extra))
        }
        return steps
    }

    var destination: URL? {
        let base: String
        var query: [URLQueryItem] = []
        switch kind {
        case .route, .karte:
            base = "https://maps.apple.com/"
            query = [URLQueryItem(name: kind == .route ? "daddr" : "q", value: value)]
        case .kurzbefehl:
            base = "shortcuts://run-shortcut"
            query = [URLQueryItem(name: "name", value: value)]
            if !extra.isEmpty {
                query.append(URLQueryItem(name: "input", value: "text"))
                query.append(URLQueryItem(name: "text", value: extra))
            }
        case .suche:
            base = "https://duckduckgo.com/"
            query = [URLQueryItem(name: "q", value: value)]
        default: return nil
        }
        var c = URLComponents(string: base)
        c?.queryItems = query
        let encoded = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = encoded
        return c?.url
    }
}
