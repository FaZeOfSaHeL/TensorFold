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
    print("COMMAND_TESTS_OK")
}
