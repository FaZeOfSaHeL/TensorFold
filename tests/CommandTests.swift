import Foundation

func runCommandTests() {
    precondition(ChatCommand.parse("/live Licht an")?.argument == "Licht an")
    for kind in LiveInstruction.Kind.allCases {
        let start = kind.onPage ? "Web https://example.org\n" : ""
        let plan = try! LiveInstruction.parse(start + kind.example)
        precondition(plan.last?.kind == kind)
        precondition((try? LiveInstruction.parse(plan.map(\.line).joined(separator:"\n"))) == plan)
    }
    for bad in ["", "Scrolle runter", "Licht vielleicht", "Web file:///private", "Web https://name@beispiel.de",
                "Öffne whatsapp://", "Nachricht Hallo | +123", "Termin X | 2027-02-31 13:15",
                "Kopiere 12\u{202e}34", String(repeating:"Einstellungen\n", count:9)] {
        precondition((try? LiveInstruction.parse(bad)) == nil, bad)
    }
    precondition((try? LiveInstruction.parse("Kurzbefehl Unbekannt",proposalFor:"Aktiviere Fokus")) == nil)
    precondition((try? LiveInstruction.parse("Web https://example.org",proposalFor:"Zeig die News")) == nil)
    let shortcut = try! LiveInstruction.parse("Kurzbefehl Büro & Musik | +1 & =x").first!
    let parts = URLComponents(url:shortcut.destination!,resolvingAgainstBaseURL:false)!
    precondition(parts.host == "run-shortcut" && parts.queryItems?.count == 3)
    precondition(parts.queryItems?.last?.value == "+1 & =x")
    precondition(LiveInstruction.date("2027-01-15 14:30") != nil)
    print("LIVE_PLAN_OK")
    precondition(ChatCommand.parse("/funktionen")?.name == "/funktionen")
    precondition(TensorFoldFeatures.isHelp("Was kannst du alles?"))
    precondition(TensorFoldFeatures.isHelp("Was sind deine neuen Funktionen?"))
    precondition(TensorFoldFeatures.isHelp("Kannst du auf meine Notizen zugreifen?"))
    precondition(TensorFoldFeatures.isHelp("Und wie geht das?", previous: "Was kannst du mit Obsidian?"))
    precondition(!TensorFoldFeatures.isHelp("Was weißt du über mich?"))
    let info = TensorFoldFeatures.context(query: "Was kannst du alles?", previous: "", state: "Offline", temporary: false, help: true, limit: 4600)
    precondition(info.contains("/notiz") && info.contains("/python") && info.contains("/deep") && info.contains("/projekte"))
    let bill = TensorFoldFeatures.context(query: "Prüfe meine Rechnung", previous: "", state: "Gerätezugriff aus", temporary: false, help: false, limit: 1320)
    precondition(bill.contains("Texterkennung") && bill.contains("Gerätezugriff aus"))
    let temp = TensorFoldFeatures.context(query: "Was kannst du?", previous: "", state: "", temporary: true, help: true, limit: 1000)
    precondition(!temp.contains("/deep") && temp.contains("Temporär"))
    print("CAPABILITY_CONTEXT_OK")
    precondition(ChatCommand.parse("") == nil)
    precondition(ChatCommand.parse("/merkel") == nil)
    precondition(ChatCommand.parse("Bitte /web") == nil)
    precondition(ChatCommand.parse(" /MERKE   Neues Projekt ")?.argument == "Neues Projekt")
    precondition(ChatCommand.parse("/web Suchbegriff")?.name == "/web")
    precondition(ChatCommand.parse("/erinnere 10m kurzer Test")?.reminder?.delay == 600)
    precondition(ChatCommand.parse("/erinnere 2h kurzer Test")?.reminder?.delay == 7200)
    precondition(ChatCommand.parse("/erinnere 31d zu lang")?.reminder == nil)
    precondition(ChatCommand.parse("/erinnere 0m zu kurz")?.reminder == nil)
    precondition(ChatCommand.parse("/erinnere 3m")?.reminder == nil)
    precondition(ChatCommand.suggestion(for: "Ich bevorzuge kurze Antworten.") != nil)
    precondition(ChatCommand.suggestion(for: "Ich bevorzuge mein Passwort.") == nil)
    precondition(ChatCommand.suggestion(for: "Ich arbeite als Tester?") == nil)
    let plan = "Erstelle einen konkreten Plan für dieses Vorhaben.\n"
    let first = ChatStarter.insert(plan, into: "", hasMessages: false)
    precondition(first == plan)
    for existing in [plan, plan + "\n" + plan, "Vorhaben.", "  \n", "Text\r\n", "let x = 1"] {
        precondition(ChatStarter.insert(plan, into: existing, hasMessages: false) == nil)
        precondition(ChatStarter.insert("Code prüfen", into: existing, hasMessages: false) == nil)
    }
    precondition(ChatStarter.insert(plan, into: "", hasMessages: true) == nil)
    precondition(ChatStarter.insert("", into: "", hasMessages: false) == nil)
    precondition(ChatStarter.insert(plan, into: "", hasMessages: false) == plan)
    print("STARTER_TESTS_OK")
    precondition(ChatCommand.parse("/python print(5)")?.argument == "print(5)")
    precondition(ChatCommand.parse("/python\nfor i in range(3):\n    print(i)")?.argument == "for i in range(3):\n    print(i)")
    precondition(ChatCommand.parse("/python3rd") == nil)
    precondition(ChatCommand.parse("/notiz Mein Entwurf")?.argument == "Mein Entwurf")
    precondition(ChatCommand.parse("/obsidian Konferenz")?.argument == "Konferenz")
    precondition(ChatCommand.parse("/projekte")?.name == "/projekte")
    precondition(ChatCommand.parse("/woche")?.name == "/woche")
    print("COMMAND_TESTS_OK")
}
