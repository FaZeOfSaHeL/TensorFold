import Foundation

@main
struct ChatTests {
    static func main() throws {
        try runModelTests()
        runContextTests()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = ChatStore(documentsURL: root)
        let empty = try store.loadAllThreads()
        precondition(empty.threads.isEmpty && empty.unreadable == 0)
        let id = UUID()
        let folder = root.appendingPathComponent("Chats")
        let path = folder.appendingPathComponent("\(id.uuidString).json")
        let old = """
        {"id":"\(id.uuidString)","title":"Test","createdAt":"2026-01-01T10:00:00Z",
         "updatedAt":"2026-01-02T10:00:00Z","compactedSummary":"Alt",
         "messages":[{"id":"\(UUID().uuidString)","role":"user","content":"Frage",
         "thinking":"","toolRecords":[],"statsLine":"","hitMaxOutput":false,
         "attachmentTitle":"Bericht.pdf"}]}
        """
        try Data(old.utf8).write(to: path)
        let first = try store.loadAllThreads()
        precondition(first.unreadable == 0 && first.threads.count == 1)
        var chat = first.threads[0]
        precondition(chat.replayStart == 0 && chat.messages[0].document == nil)
        precondition(chat.messages[0].attachmentTitle == "Bericht.pdf")
        let unchanged = try Data(contentsOf: path)
        precondition(unchanged == Data(old.utf8))
        var doc = AttachedDocument(filename: "Bericht.pdf", text: "Anhang: ÄÖÜ 📄 Beispieltext-7945", pageCount: 6, wasTruncated: true)
        precondition(doc.retainedCopy == nil)
        chat.messages[0].document = doc.retainedCopy
        try store.saveThread(chat)
        let privateData = try String(contentsOf: path, encoding: .utf8)
        precondition(!privateData.contains("Beispieltext-7945"))
        doc.keepInHistory = true
        chat.messages[0].document = doc.retainedCopy
        for i in 1...9 {
            chat.messages.append(PersistedMessage(id: UUID(), role: i % 2 == 0 ? "user" : "assistant",
                content: "Nachricht \(i)", thinking: "", toolRecords: [], statsLine: "", hitMaxOutput: false))
        }
        chat.compactedThroughCount = 2
        let messageID = chat.messages[0].id
        let img = try store.storeImageData(Data([1, 2, 3]), messageId: messageID)
        chat.messages[0].imageFilename = img
        try store.saveThread(chat)
        let bad = folder.appendingPathComponent("beschädigt.json")
        try Data("{".utf8).write(to: bad)
        let restored = try ChatStore(documentsURL: root).loadAllThreads()
        precondition(restored.unreadable == 1 && restored.threads.count == 1)
        let loaded = restored.threads[0]
        precondition(loaded.messages[0].document == doc && loaded.replayStart == 2)
        precondition(loaded.messages.count == 10 && !loaded.toMarkdown().contains("Beispieltext-7945"))
        chat.compactedThroughCount = 100
        precondition(chat.replayStart == 0)
        chat.compactedThroughCount = -1
        precondition(chat.replayStart == 0)
        chat.compactedThroughCount = 4
        chat.compactedSummary = "  "
        precondition(chat.replayStart == 0)
        let blocked = root.appendingPathComponent("blocked")
        try Data([1]).write(to: blocked)
        do {
            try ChatStore(documentsURL: blocked).saveThread(loaded)
            preconditionFailure("Storage error not reported")
        } catch { }
        let deleted = try store.deleteThread(loaded)
        precondition(deleted == 0 && !fm.fileExists(atPath: path.path))
        precondition(!fm.fileExists(atPath: folder.appendingPathComponent("Images/" + img).path))
        precondition(fm.fileExists(atPath: bad.path))
        print("CHAT_TESTS_OK")
    }
}
