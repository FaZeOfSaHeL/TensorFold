import Foundation

func runCommandTests() {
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
