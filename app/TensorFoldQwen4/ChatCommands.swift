import Foundation

struct ChatCommand {
    let name: String
    let argument: String

    static func parse(_ text: String) -> Self? {
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard start.hasPrefix("/") else { return nil }
        let parts = start.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        let key = String(parts[0]).lowercased()
        guard ["/live", "/merke", "/erinnere", "/web", "/deep", "/wissen", "/diagramm", "/compact", "/hilfe", "/funktionen", "/aufgaben", "/python", "/notiz", "/obsidian", "/projekte", "/tag", "/woche"].contains(key) else { return nil }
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

// Only app-owned facts. Runtime details come from the current session, not
// from a previous model answer, an attachment, a note or an online source.
enum TensorFoldFeatures {
    struct Topic {
        let title: String
        let keywords: [String]
        let instructions: String
        init(_ title: String, _ match: String, _ instructions: String) {
            self.title = title
            keywords = match.components(separatedBy: "|")
            self.instructions = instructions
        }
    }
    static let topics = [
        Topic("iPhone live steuern", "iphone|handy|geratesteuer|vollzugriff|live-modus|kurzbefehl|fernsteuer|bediene|scrolle|taschenlampe|aktionen",
              "Mit /live öffnest du iPhone Live. Lokale Planung, Sprachbefehle, Bildschirmfotos, Texterkennung, auf Wunsch zeitlich begrenzte iOS-Bildschirmfreigabe bei passendem System und Signierung. Kein freies Tippen in anderen Apps. Web, Karten, Entwürfe, Erinnerungen, Teilen, Licht, Helligkeit, Akku, Vorlesen, Wartezeiten, Vibration und Kurzbefehle mit Rückgabe und Prüftext. Routinen bleiben lokal, Versand manuell. Bildschirmtext nur einzeln bestätigt zum gekoppelten PC. Ich sehe keinen Bildschirm im normalen Chat."),
        Topic("Obsidian und Gedächtnis", "obsidian|wiki|notiz|vault|wissens|wissen|gedachtn|merk|erinnerst|beleg|semantisch",
              "Globus → Obsidian → Vault als Wissen hinzufügen. Automatische lokale Suche kombiniert Begriffe und Bedeutung. Verwende nur mitgeschickte Auszüge und verweise mit [N1] usw. /wissen öffnet die Ablage, /merke einen Vorschlag. Wiki-Pflege ergänzt Quellen und Übersichten nach Prüfung, automatisch nur nach Freigabe je Vault. Raw bleibt erhalten."),
        Topic("Projekte, Planung und Graph", "dashboard|projekt|plan|termin|aufgab|woche|heute|kanban|graph|canvas|bases|finanz|rechnung|karte|ort |person|entscheidung|folien|entwickl|verknupf",
              "/obsidian öffnet Dashboard und Suche. /projekte öffnet Kanban, /tag die Planung und /woche die Wochenprüfung. Aufgaben, Personen, Finanzen, Orte, Entwickler-Wiki, Belegvergleich, Graph, Folien, Canvas- und Bases-Export. Tages- und Wochenberichte beim Öffnen nach Aktivierung."),
        Topic("Web und Deep Research", "internet|online|web|such|recherch|deep|vergleich|aktuell|neueste|quelle|http|preis|nachricht",
              "/web für öffentliche Suche, /deep für mehrere Anfragen, bis zu acht HTTPS-Seiten samt lesbaren PDFs, Quellen [1] und Markdown-Bericht. || trennt Suchaufträge. Lokaler Notizvergleich separat. /notiz mit HTTPS-Link öffnet den Web Clipper. Suchtext geht an den Suchdienst. Keine privaten Daten eingeben."),
        Topic("Erfassen und Dokumente", "dokument|datei|office|word|pdf|rechnung|scan|foto|bild|ocr|dikt|sprache|ton |vorles|skizz|kamera|kurzbefehl|siri|widget|mikro",
              "Anhänge, Fotos, PDF, Office und lokale Texterkennung. /notiz bereitet Text, Scan, Sprachnotiz oder Skizze im Dashboard vor. Auch über Kurzbefehle und Widget nach iOS-Freigabe. Diktat und Vorlesen im Chat."),
        Topic("Code, GitHub und Daten", "python|code|github|javascript|skript|programm|rechne|rechnung|statistik|diagramm|tabelle|datenanalys|auswert|csv|excel|fehler|zahlen",
              "/python öffnet die Offline-Konsole mit Python 3, Standardbibliothek und print. Du schreibst Code, der Nutzer startet ihn und kann Ausgaben anhängen. Kein Netz oder Gerätepfad in Python. /diagramm für Zahlentabellen. Einstellungen → GitHub für Dateien, Änderungen und Branches mit passenden Rechten."),
        Topic("Modelle, Chat und Geräte", "modell|model|qwen|llama|gguf|download|speicher|kontext|tempora|warteschlange|parallel|sync|sicher|sperr|verlauf|zugriff|erlaub|berechtig|gerat|iphone|computer|pc |werkzeug|freigab|einstell|chat|erinnerung",
              "Modelle erkennt vorhandene Modelle und zeigt Downloads mit Fortschritt. Projekte, Antwortversionen und /compact für den Verlauf. /aufgaben zeigt die Warteschlange. /erinnere 10m Pause bereitet eine Erinnerung vor. Einstellungen für Gerätezugriff, Sperre, Sicherungen, optionalen Chat-Sync und PC-Kopplung. Kein freier Zugriff auf andere Apps. Vault-Sync separat.")
    ]
    static func normalize(_ input: String) -> String {
        String(input.prefix(1200)).lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "ß", with: "ss").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func isHelp(_ query: String, previous: String = "") -> Bool {
        let q = normalize(query)
        if q.range(of: #"\b(?:wer bist du|was kannst du(?: alles)?(?:\s*[?.!,]|$| (?:mit|in|so|jetzt|mir bieten|noch|eigentlich|heute|fur mich|seit))|was kann tensorfold|was hast du (?:alles )?drauf|was ist neu bei dir|was gibt es neues bei dir|wie kannst du mir helfen|welches modell (?:bist|nutzt|verwendest) du|deine (?:neuen |aktuellen )?(?:funktionen|fahigkeiten|tools|werkzeuge|rechte|moglichkeiten|grenzen)|welche (?:neuen )?(?:funktionen|werkzeuge|tools|rechte|zugriffe|moglichkeiten|befehle|fahigkeiten) (?:hast du|gibt es|kannst du|stehen dir)|hast du (?:\w+ ){0,3}(?:vollzugriff|zugriff|internet|webzugang)|(?:kannst|darfst) du .{0,70}zugreifen|wie (?:nutze|aktiviere|verbinde) ich (?:dich|tensorfold|obsidian|bei dir)|what can you do|your capabilities|who are you)"#, options: .regularExpression) != nil { return true }
        if q.range(of: #"^(?:kannst du|unterstutzt du|beherrschst du|darfst du) (?:selbst |auch )?(?:ins internet|im web|im internet|webseiten|online|python|javascript|github|obsidian|dateien|bilder|pdfs?|deep research|recherchieren)(?: (?:lesen|ausfuhren|durchsuchen|recherchieren|nutzen|bearbeiten|verstehen|code|suchen))*[?.! ]*$"#, options: .regularExpression) != nil { return true }
        return !previous.isEmpty && q.count < 90 && ["und ", "wie geht das", "wie genau", "was noch", "mehr dazu", "wo genau"].contains(where: { q.hasPrefix($0) }) && isHelp(previous)
    }

    static func context(query: String, previous: String, state: String, temporary: Bool, help: Bool, limit: Int) -> String {
        let base = "Du bist TensorFold für iOS. Unterscheide Chat und App. Erfinde keine Freigaben, Ergebnisse oder Aktionen."
        var pieces = [base, state]
        if temporary {
            pieces.append("Temporär und lokal. Kein Web, Vault, gespeichertes Wissen, PC oder Geräteaktionen. Texte, Code, manuelle Anhänge und /diagramm möglich.")
        } else {
            pieces.append("App-Funktionen: Obsidian, semantisches Gedächtnis, Wiki-Pflege, Deep Research, Scans, Python, Tabellen, GitHub, Modelle, Projekte und Aufgaben. /funktionen zeigt die Übersicht.")
            pieces.append(help ? "Erkläre die angefragten Funktionen mit aktuellem Status und Bedienweg. Keine Aktion ausführen." : "Löse die Aufgabe direkt. Nenne nur hilfreiche Bedienwege, keine allgemeine Aufzählung.")
            let shortFollowup = help && ["und ", "wie geht das", "mehr dazu", "wie genau"].contains { normalize(query).hasPrefix($0) }
            let q = normalize(query + (shortFollowup ? " " + previous : ""))
            let matches = topics.filter { topic in topic.keywords.contains { q.contains($0) } }
            let chosen = help && matches.isEmpty ? topics : matches
            pieces += chosen.map(\.instructions)
            if help { pieces.append("Bei manuellen Aktionen formuliere „Du kannst in der App …“. Python startet der Nutzer. Websuche übermittelt Suchtext. Chat-Sync und automatische Wiki-Änderungen sind optional.") }
        }
        var result = ""
        for part in pieces where result.count + part.count + 1 <= limit {
            result += "\n" + part
        }
        return result
    }
}

/// A stale button action must never append a second copy or overwrite a restored draft.
enum ChatStarter {
    static func insert(_ template: String, into draft: String, hasMessages: Bool) -> String? {
        guard !hasMessages, draft.isEmpty, !template.isEmpty else { return nil }
        return template
    }
}
