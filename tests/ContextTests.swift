import Foundation

func runContextTests() {
    precondition(!HistoryContext.acceptReplacement(completed: false, content: "Abgebrochen"))
    precondition(!HistoryContext.acceptReplacement(completed: true, content: " \n"))
    precondition(HistoryContext.acceptReplacement(completed: true, content: "Neue Antwort"))
    typealias Entry = HistoryContext.Entry
    let question = "Was steht auf Seite drei?"
    let long = String(repeating: "Wörter 📄 ", count: 1000)
    let file = Entry(role: "user", content: question, attachmentTitle: "Plan.pdf", attachedText: long)
    let body = file.body(limit: 100)
    precondition(body.hasPrefix(question) && body.contains("Plan.pdf") && body.hasSuffix("[truncated]"))
    precondition(body.count <= 100 && file.body(limit: question.count) == question)
    let legacy = Entry(role: "user", content: question, attachmentTitle: "Alt.pdf")
    precondition(legacy.body(limit: 100).contains("Attachment unavailable"))

    func pair(_ id: String) -> [Entry] {
        [Entry(role: "user", content: "question-\(id)"), Entry(role: "assistant", content: "answer-\(id)")]
    }
    let turns = pair("A") + pair("B") + pair("C") + pair("D")
    let manual = HistoryContext.batch(turns, from: 0, summary: "", keepTail: 2, limit: 2000)
    let auto = HistoryContext.batch(turns, from: 0, summary: "", keepTail: 4, limit: 2000)
    precondition(manual?.end == 6 && auto?.end == 4)
    precondition(HistoryContext.batch(pair("A"), from: 0, summary: "", keepTail: 2, limit: 2000) == nil)
    let short = HistoryContext.batch(pair("A") + pair("B"), from: 0, summary: "", keepTail: 4, limit: 2000)
    precondition(short?.end == 2)

    let history = pair("old") + [file, Entry(role: "assistant", content: "first " + long)] + turns
    let previous = "wichtige Entscheidung"
    guard let batch = HistoryContext.batch(history, from: 2, summary: previous, keepTail: 2, limit: 400) else {
        preconditionFailure("Expected a complete first turn")
    }
    precondition(batch.end == 4 && batch.transcript.count <= 400)
    precondition(batch.transcript.hasPrefix("Existing summary:\n" + previous))
    precondition(batch.transcript.contains(question) && batch.transcript.contains("first "))
    precondition(!batch.transcript.contains("question-old") && !batch.transcript.contains("question-A"))
    let next = HistoryContext.batch(history, from: batch.end, summary: previous, keepTail: 2, limit: 400)
    precondition(next?.transcript.contains("question-A") == true && next?.end == history.count - 2)
    precondition(HistoryContext.batch(history, from: 2, summary: long, keepTail: 2, limit: 400) == nil)

    let replay = HistoryContext.replay(turns + pair("E"), from: 4, limit: 2000)
    precondition(!replay.contains("answer-B") && replay.contains("question-C") && replay.contains("answer-E"))
    let tight = HistoryContext.replay(pair("A") + [file, Entry(role: "assistant", content: "latest " + long)],
                                      from: 0, limit: 400)
    precondition(tight.count <= 400 && tight.contains(question) && tight.contains("latest "))
    precondition(!tight.contains("answer-A"))
    precondition(HistoryContext.replay([], from: 0, limit: 2000).isEmpty)
    precondition(HistoryContext.replay(turns, from: 99, limit: 2000).contains("question-A"))
    print("CONTEXT_TESTS_OK")
}
