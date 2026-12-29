import Foundation

func runNotebookTests() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tf-board-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let session = NotebookFiles(folder: DeviceFolder(root: root), scope: UUID())
    func args(_ object: [String: Any]) throws -> NotebookRequest {
        try JSONDecoder().decode(NotebookRequest.self, from: JSONSerialization.data(withJSONObject: object))
    }
    func save(_ object: [String: Any]) throws -> String {
        let data = try session.respond("save", args(object))
        return try JSONDecoder().decode([String:String].self, from: data)["path"]!
    }
    let text = "---\r\ntype: project\r\nstatus: active\r\n---\r\n- [ ] Prüfen 🔁 every month 📅 2028-01-31\r\n"
    let path = try save(["kind":"md","name":"Board","text":text])
    let page = try session.catalog()
    precondition(page.rows.count == 1 && path == page.rows[0].path)
    let stamp = page.rows[0].stamp
    let edit = try args(["at":2,"path":path,"stamp":stamp,"kind":"status","old":"status: active","lines":["status: partial"]])
    _ = try session.respond("patch", edit)
    precondition((try? session.respond("patch", edit)) == nil)
    let first = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    precondition(first == text.replacingOccurrences(of: "status: active", with: "status: partial"))
    let task = "- [ ] Prüfen 🔁 every month 📅 2028-01-31"
    let patch = try args(["at":4,"path":path,"stamp":WikiMaintenance.digest(first),"kind":"task","old":task,
                          "lines":[task.replacingOccurrences(of: "[ ]", with: "[x]"),task.replacingOccurrences(of:"2028-01-31",with:"2028-02-29")]])
    _ = try session.respond("patch", patch)
    let latest = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    precondition(latest.contains("2028-02-29"))
    let invalid = try args(["at":2,"path":path,"stamp":stamp,"kind":"status","old":"status: active","lines":["evil"]])
    precondition((try? NotebookFiles.patch(text, invalid)) == nil)
    let proof = "---\r\ntitle: Plan\r\nconfidence: mixed\r\n---\r\nconfidence: mixed\r\n"
    let confirm = try args(["at":2,"kind":"confidence","old":"confidence: mixed","lines":["confidence: confirmed"]])
    let confirmed = try NotebookFiles.patch(proof, confirm)
    precondition(confirmed == "---\r\ntitle: Plan\r\nconfidence: confirmed\r\n---\r\nconfidence: mixed\r\n")
    let forged = try args(["at":4,"kind":"confidence","old":"confidence: mixed","lines":["confidence: confirmed"]])
    let badValue = try args(["at":2,"kind":"confidence","old":"confidence: mixed","lines":["confidence: dangerous"]])
    precondition((try? NotebookFiles.patch(proof, forged)) == nil)
    precondition((try? NotebookFiles.patch(proof, badValue)) == nil)
    precondition((try? NotebookFiles.patch(confirmed, confirm)) == nil)
    let withBOM = "\u{FEFF}---\r\ntitle: Plan\nconfidence: mixed\r\n---\nKurzer Text"
    let intact = try NotebookFiles.patch(withBOM, confirm)
    precondition(intact == withBOM.replacingOccurrences(of:"confidence: mixed",with:"confidence: confirmed"))
    precondition((try? NotebookFiles.patch("---\nname: text\nconfidence: mixed\n", confirm)) == nil)
    let week = try save(["kind":"weekly","date":"2026-03-16","name":"Auswertung","text":"Wochenbericht"])
    precondition(week == "TensorFold/Wochenberichte/2026-03-16.md")
    precondition((try? save(["kind":"weekly","date":"2026-03-16","name":"Ersatz","text":"Ersatz"])) == nil)
    precondition((try? save(["kind":"weekly","date":"2026-03-16","name":"Nachtrag","text":"Nachtrag","stamp":WikiMaintenance.digest("Wochenbericht")])) == nil)
    let weeklyText = try String(contentsOf: root.appendingPathComponent(week), encoding:.utf8)
    precondition(weeklyText == "Wochenbericht")
    let daily = try save(["kind":"daily","date":"2026-03-19","name":"Heute","text":"Tagesplan"])
    precondition((try? save(["kind":"daily","date":"2026-03-19","name":"Ersatz","text":"Ersatz"])) == nil)
    let dailyAgain = try save(["kind":"daily","date":"2026-03-19","name":"Heute","text":"\nNachtrag","stamp":WikiMaintenance.digest("Tagesplan")])
    precondition(daily == dailyAgain)
    let read = try String(contentsOf: root.appendingPathComponent(daily), encoding:.utf8)
    precondition(read == "Tagesplan\nNachtrag")
    let canvas = try save(["kind":"canvas","name":"Plan","text":"{\"nodes\":[{\"id\":\"0123456789abcdef\",\"type\":\"file\",\"file\":\"\(path)\"}],\"edges\":[]}"])
    precondition(canvas.hasSuffix(".canvas"))
    let base = try String(contentsOfFile: "Dashboard.base", encoding:.utf8)
    let dashboard = try save(["kind":"base","name":"Board","text":base])
    precondition(dashboard.hasSuffix(".base"))
    precondition((try? save(["kind":"base","name":"Board","text":"bad"])) == nil)
    print("NOTEBOOK_TESTS_OK")
}
