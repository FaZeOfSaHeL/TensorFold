import Foundation

func runAssistantTests() throws {
    let a = UUID(), b = UUID()
    var q = PromptQueue()
    q.items = [
        PendingPrompt(thread: b, text: "B", route: "PC", search: "Web"),
        PendingPrompt(thread: a, text: "A", route: "PC", search: "Offline"),
        PendingPrompt(thread: a, text: "L", route: "Gerät", search: "Auto")
    ]
    precondition(q.next(thread: a, route: "PC")?.text == "A")
    precondition(q.next(thread: a, route: "Gerät")?.text == "L")
    precondition(q.next(thread: b, route: "Gerät") == nil)
    q.items[1].stage = .running
    precondition(q.next(thread: a, route: "Gerät") == nil)
    var restored = try JSONDecoder().decode(PromptQueue.self, from: JSONEncoder().encode(q))
    restored.recover()
    precondition(restored.paused && restored.items[1].stage == .interrupted)
    restored.paused = false
    precondition(restored.next(thread: a, route: "PC") == nil)
    q.finish(q.items[1].id, success: true)
    precondition(q.items.count == 2)
    q.finish(q.items[0].id, success: false)
    precondition(q.items[0].stage == .interrupted && q.paused)
    var prefs = PersonalSettings()
    prefs.notes = [
        PersonalNote(text: "Orangen", project: "Obst", permanent: true),
        PersonalNote(text: "Kaffee trinken", project: nil, permanent: false)
    ]
    let active = prefs.context("KAFFEE", project: "Obst")
    precondition(active.contains("Orangen") && active.contains("trinken"))
    precondition(!prefs.context("Tee", project: "Büro").contains("Orangen"))
    precondition(!prefs.context("Tee", project: nil).contains("trinken"))
    let semantic = prefs.context("Tee", project: "Büro", similar: Set(prefs.notes.map(\.id)))
    precondition(semantic.contains("trinken") && !semantic.contains("Orangen"))
    prefs.useNotes = false
    precondition(!prefs.context("KAFFEE", project: "Obst").contains("trinken"))
    precondition(prefs.outputCap(4096, hot: false, low: true) == 768)
    precondition(prefs.outputCap(4096, hot: true, low: false) == 384)
    precondition(prefs.outputCap(128, hot: true, low: true) == 128)
    print("ASSISTANT_TESTS_OK")
}
