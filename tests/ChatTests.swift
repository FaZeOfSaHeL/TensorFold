import Foundation

@main
struct ChatTests {
    static func main() throws {
        try runModelTests()
        try runAssistantTests()
        try runCloudTests()
        try runTableDataTests()
        runCommandTests()
        try runDownloadTests()
        #if canImport(Compression)
        try runOfficeTests()
        #endif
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
        var versions = ReplyVersions()
        func answer(_ text: String) -> ReplySnapshot {
            ReplySnapshot(content: text, thinking: "", toolRecords: [], statsLine: "", hitMaxOutput: false)
        }
        versions.recordReplacement(of: answer("A"))
        versions.recordReplacement(of: answer("B"))
        let picked = versions.select(0, replacing: answer("C"))
        precondition(picked?.content == "A" && versions.count == 3 && versions.index == 0)
        versions.recordReplacement(of: answer("A"))
        let earlier = versions.select(2, replacing: answer("D"))
        precondition(earlier?.content == "C" && versions.count == 4 && versions.index == 2)
        var edited = loaded
        edited.messages[1].versions = versions
        edited.project = "Testprojekt"
        edited.pinned = true
        edited.customTitle = "Mein Gespräch"
        edited.title = edited.customTitle!
        edited.draft = DraftSnapshot(text: "Später", document: doc, photo: Data([4,5]))
        try store.saveThread(edited)
        try store.backup(edited)
        let latest = try store.loadAllThreads().threads.first!
        precondition(latest.draft?.document == doc && latest.draft?.text == "Später")
        precondition(latest.draft?.photo == Data([4,5]) && latest.project == "Testprojekt")
        precondition(latest.messages[1].versions?.index == 2 && latest.customTitle == "Mein Gespräch")
        let backups = try store.backups()
        precondition(backups.count == 2 && backups.first(where: { !$0.manual })?.thread.title == loaded.title)
        let recovered = try store.makeCopy(of: backups.first(where: { $0.manual })!.thread, title: "Kopie")
        precondition(recovered.id != edited.id && recovered.messages[0].imageFilename != img)
        precondition(recovered.draft?.text == "Später" && recovered.project == edited.project)
        let imageCopy = folder.appendingPathComponent("Images/" + recovered.messages[0].imageFilename!)
        precondition(fm.fileExists(atPath: imageCopy.path))
        var confidential = doc
        confidential.keepInHistory = false
        edited.draft?.document = confidential
        edited.messages[0].document = confidential
        edited.archived = true
        precondition(!edited.isActive)
        edited.archived = false
        edited.trashedAt = Date()
        try store.saveThread(edited)
        let library = try store.loadAllThreads()
        let hidden = library.threads.first(where: { $0.id == edited.id })!
        precondition(!hidden.isActive && hidden.draft?.document == nil && hidden.messages[0].document == nil)
        edited.trashedAt = nil
        precondition(edited.isActive && ChatThread.sortedForLibrary(edited, recovered))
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
        precondition(fm.fileExists(atPath: imageCopy.path))
        precondition(fm.fileExists(atPath: bad.path))
        print("CHAT_TESTS_OK")
    }
}

#if canImport(Compression)
private func runOfficeTests() throws {
    // Tiny, deterministic ZIP fixtures. The document and spreadsheet use raw DEFLATE.
    let word = Data(base64Encoded: "UEsDBBQAAAAIAAAAIQAzop0pVQAAAJEAAAARAAAAd29yZC9kb2N1bWVudC54bWyzKbdKyU8uzU3NK1GoyM3JK7Yqt1UqLcqzKkktLlGysym3SspPqQTRBSCiCESU2Llm5imoJeYWWCtUladm2uiDxEBkEZgsQFfuUoRVkT7McH2EI+wAUEsBAhQAFAAAAAgAAAAhADOinSlVAAAAkQAAABEAAAAAAAAAAAAAAIABAAAAAHdvcmQvZG9jdW1lbnQueG1sUEsFBgAAAAABAAEAPwAAAIQAAAAAAA==")!
    let sheet = Data(base64Encoded: "UEsDBBQAAAAIAAAAIQB4GalSHgAAACIAAAAUAAAAeGwvc2hhcmVkU3RyaW5ncy54bWyzKS4usbMpzrSzKbFzLCrJzE7NsdEHiuiDhPRBkgBQSwMEFAAAAAgAAAAhAObfKqtHAAAAbAAAABgAAAB4bC93b3Jrc2hlZXRzL3NoZWV0MS54bWyzKc8vyi7OSE0tsbMBUy6JJYl2NkX55XY2yQpFtkqOhkoKJbZKxUp2NmV2Bjb6ZXY2+slQOSdDsKiJEVxYH6xRH8kkfYQFAFBLAQIUABQAAAAIAAAAIQB4GalSHgAAACIAAAAUAAAAAAAAAAAAAACAAQAAAAB4bC9zaGFyZWRTdHJpbmdzLnhtbFBLAQIUABQAAAAIAAAAIQDm3yqrRwAAAGwAAAAYAAAAAAAAAAAAAACAAVAAAAB4bC93b3Jrc2hlZXRzL3NoZWV0MS54bWxQSwUGAAAAAAIAAgCIAAAAzQAAAAAA")!
    let plain = Data(base64Encoded: "UEsDBBQAAAAAAAAAIQBxcNP7BwAAAAcAAAAOAAAAZG9jcy9Ob3Rpei50eHRHcsO8w59lUEsDBBQAAAAAAAAAIQDSeGkZBwAAAAcAAAAIAAAAQmlsZC5wbmdJZ25vcmVkUEsBAhQAFAAAAAAAAAAhAHFw0/sHAAAABwAAAA4AAAAAAAAAAAAAAIABAAAAAGRvY3MvTm90aXoudHh0UEsBAhQAFAAAAAAAAAAhANJ4aRkHAAAABwAAAAgAAAAAAAAAAAAAAIABMwAAAEJpbGQucG5nUEsFBgAAAAACAAIAcgAAAGAAAAAAAA==")!
    let traversal = Data(base64Encoded: "UEsDBBQAAAAIAAAAIQD7OSuCBQAAAAMAAAANAAAALi4vdW5zYWZlLnR4dEtKTAEAUEsBAhQAFAAAAAgAAAAhAPs5K4IFAAAAAwAAAA0AAAAAAAAAAAAAAIABAAAAAC4uL3Vuc2FmZS50eHRQSwUGAAAAAAEAAQA7AAAAMAAAAAAA")!
    let entities = Data(base64Encoded: "UEsDBBQAAAAIAAAAIQDyMMShQgAAAFEAAAARAAAAd29yZC9kb2N1bWVudC54bWyzUXTxdw6JDHBVSMlPLs1NzStRiLZRdPUL8QyJVChJLS5RUCrNK0/MK0lNUbKLtbOBqbKzKbFTA8lb2+gDOfpwcQBQSwECFAAUAAAACAAAACEA8jDEoUIAAABRAAAAEQAAAAAAAAAAAAAAgAEAAAAAd29yZC9kb2N1bWVudC54bWxQSwUGAAAAAAEAAQA/AAAAcQAAAAAA")!
    let paragraphs = try OfficeReader.text(from: word, ext: "docx")
    let cells = try OfficeReader.text(from: sheet, ext: "xlsx")
    let text = try OfficeReader.text(from: plain, ext: "zip")
    precondition(paragraphs == "Ein & zwei\nDrei")
    precondition(cells.contains("A1=Artikel") && cells.contains("B1=42"))
    precondition(text.contains("Grüße") && !text.contains("Ignored"))
    var changed = plain
    changed[30 + "docs/Notiz.txt".utf8.count] ^= 1
    precondition((try? OfficeReader.text(from: changed, ext: "zip")) == nil)
    precondition((try? OfficeReader.text(from: traversal, ext: "zip")) == nil)
    precondition((try? OfficeReader.text(from: entities, ext: "docx")) == nil)
    precondition((try? OfficeReader.text(from: Data(word.dropLast()), ext: "docx")) == nil)
    print("OFFICE_TESTS_OK")
}
#endif
