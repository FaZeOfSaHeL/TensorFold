import Foundation

func runCloudTests() throws {
    func pair(_ question: String, _ answer: String) -> [PersistedMessage] {
        [PersistedMessage(id: UUID(), role: "user", content: question, thinking: "", toolRecords: [],
                          statsLine: "", hitMaxOutput: false),
         PersistedMessage(id: UUID(), role: "assistant", content: answer, thinking: "", toolRecords: [],
                          statsLine: "", hitMaxOutput: false)]
    }

    let t = Date()
    var local = ChatThread(id: UUID(), title: "Test", createdAt: t, updatedAt: t,
                           compactedSummary: "hidden-summary", messages: pair("Frage", "Antwort"))
    local.project = "Testprojekt"
    local.pinned = true
    local.draft = DraftSnapshot(text: "hidden-draft", document: nil, photo: Data([1, 2]))
    var attachment = AttachedDocument(filename: "hidden-file", text: "hidden-text", pageCount: 1, wasTruncated: false)
    attachment.keepInHistory = true
    local.messages[0].document = attachment
    local.messages[0].attachmentTitle = attachment.filename
    local.messages[0].imageFilename = "hidden-image.jpg"
    local.messages[1].thinking = "hidden-thinking"
    local.messages[1].toolRecords = [ToolExecutionRecord(name: "clipboard", argumentsSummary: "hidden-input",
                                                       output: "hidden-output", durationMs: 2, isError: false)]
    var old = ReplyVersions()
    old.recordReplacement(of: ReplySnapshot(content: "hidden-old", thinking: "", toolRecords: [], statsLine: "", hitMaxOutput: false))
    local.messages[1].versions = old
    let outgoing = CloudPlan.plan(local: local, cursor: nil, versions: [])
    guard let first = outgoing.upload else { preconditionFailure("Missing initial version") }
    let bytes = try JSONEncoder().encode(first)
    let encoded = String(decoding: bytes, as: UTF8.self)
    precondition(!encoded.contains("hidden-") && !encoded.contains("clipboard") && encoded.contains("Antwort"))
    #if canImport(CryptoKit)
    // Synthetic Node.js fixture only. No account, pairing code or live chat data.
    let desktop = Data(base64Encoded: "fKCepFazysfP3nWIYcoBPe0L0nP3CNGeUkZXLX4SXpagQ33gxPpKEubTR0TwmdqTBOmgbg98DUkWgoJoOHqBvbozUaY=")!
    let interoperabilityKey = Data(repeating: 61, count: 32)
    let testLine = Data("TensorFold Desktop UTF-8 · Straße 😄".utf8)
    let incoming = try CloudRecordCodec.open(desktop, key: interoperabilityKey)
    precondition(incoming == testLine)
    let outgoingSample = try CloudRecordCodec.seal(testLine, key: interoperabilityKey)
    print("CLOUD_WINDOWS_FIXTURE " + outgoingSample.base64EncodedString())
    let fixtureKey = Data(repeating: 23, count: 32)
    let encrypted = try CloudRecordCodec.seal(bytes, key: fixtureKey)
    let decrypted = try CloudRecordCodec.open(encrypted, key: fixtureKey)
    precondition(decrypted == bytes && encrypted != bytes)
    precondition((try? CloudRecordCodec.open(encrypted, key: Data(repeating: 24, count: 32))) == nil)
    #endif
    let decoded = try JSONDecoder().decode(CloudRevision.self, from: bytes)
    let received = CloudPlan.plan(local: nil, cursor: nil, versions: [decoded])
    guard var second = received.install else { preconditionFailure("No incoming thread") }
    precondition(second.id == local.id && second.project == local.project && second.draft == nil)
    precondition(second.messages[0].imageFilename == nil && second.messages[1].toolRecords.isEmpty)
    let same = CloudPlan.plan(local: local, cursor: first.id, versions: [first])
    precondition(same.install == nil && same.upload == nil && same.conflicts.isEmpty)
    second.messages += pair("Noch etwas?", "Ja")
    let push = CloudPlan.plan(local: second, cursor: first.id, versions: [first])
    guard let next = push.upload else { preconditionFailure("No subsequent version") }
    precondition(next.parent == first.id && push.conflicts.isEmpty)
    let pull = CloudPlan.plan(local: local, cursor: first.id, versions: [next, first])
    guard let merged = pull.install else { preconditionFailure("Failed to append new turn") }
    precondition(merged.messages.count == 4 && merged.messages[0].document == attachment)
    precondition(merged.draft?.text == "hidden-draft" && merged.pinned == true)
    precondition(merged.messages[1].versions?.count == 2 && merged.messages[1].thinking == "hidden-thinking")

    // Both sides changed after the same parent. Keep locals, make a distinct remote copy.
    var divergent = local
    divergent.messages += pair("Anderer Zweig", "Lokal")
    let conflict = CloudPlan.plan(local: divergent, cursor: first.id, versions: [first, next])
    guard let sibling = conflict.upload else { preconditionFailure("Divergent local revision lost") }
    precondition(conflict.install == nil && conflict.conflicts.map(\.id) == [next.id])
    let other = next.text.thread(conflictID: next.id)
    precondition(other?.id != local.id && other?.messages.last?.content == "Ja")
    let leaves = CloudPlan.plan(local: divergent, cursor: sibling.id, versions: [sibling, first, next])
    precondition(leaves.install == nil && leaves.upload == nil && leaves.conflicts.map(\.id) == [next.id])
    let reversed = CloudPlan.plan(local: second, cursor: next.id, versions: [next, first, sibling])
    precondition(reversed.install == nil && reversed.upload == nil && reversed.conflicts.map(\.id) == [sibling.id])
    var replacesText = second
    replacesText.messages[1].content = "Neue Version"
    let replacement = CloudRevision(text: CloudTranscript(replacesText)!, parent: first.id)
    let preserved = CloudPlan.plan(local: local, cursor: first.id, versions: [first, replacement])
    precondition(preserved.install == nil && preserved.conflicts.first?.id == replacement.id)

    precondition(CloudPlan.plan(local: local, cursor: first.id, versions: [next]).deferred)
    precondition(CloudPlan.plan(local: local, cursor: first.id, versions: []).deferred)
    precondition(CloudPlan.plan(local: nil, cursor: first.id, versions: [first]).deferred)
    precondition(CloudPlan.plan(local: local, cursor: nil, versions: [first, first]).deferred)
    local.archived = true
    precondition(CloudTranscript(local) == nil)
    local.archived = false
    local.trashedAt = Date()
    precondition(CloudTranscript(local) == nil)
    local.trashedAt = nil
    local.messages[1].content = ""
    precondition(CloudTranscript(local) == nil)
    local.messages.removeAll()
    precondition(CloudTranscript(local) == nil)
    print("CLOUD_TESTS_OK")
}
