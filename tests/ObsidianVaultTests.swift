import Foundation

func runObsidianTests() throws {
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.appendingPathComponent("tf-test-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: scratch) }

    let root = scratch.appendingPathComponent("Mein Vault + Ä", isDirectory: true)
    let nested = root.appendingPathComponent("Projekt A", isDirectory: true)
    let outside = scratch.appendingPathComponent("Außen", isDirectory: true)
    let hidden = root.appendingPathComponent(".obsidian", isDirectory: true)
    for folder in [root, nested, outside, hidden] {
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    }
    let vault = ObsidianVault(folder: DeviceFolder(root: root))
    let sample = "Eine Notiz mit [[Verweis]] und ![[Anhang.png]]."
    let note = "Projekt A/Ä + A&B.md"
    try Data(sample.utf8).write(to: root.appendingPathComponent(note))
    try Data("ABC".utf8).write(to: root.appendingPathComponent("Text.txt"))
    try Data("ABC".utf8).write(to: hidden.appendingPathComponent("Intern.md"))
    let external = outside.appendingPathComponent("Extern.md")
    try Data("ABC".utf8).write(to: external)
    try fm.createSymbolicLink(at: root.appendingPathComponent("Link.md"), withDestinationURL: external)
    try fm.createSymbolicLink(at: nested.appendingPathComponent("Sprung"), withDestinationURL: outside)
    let all = try vault.list()
    precondition(all == [note])
    let matches = try vault.list(filter: "projekt a")
    let none = try vault.list(filter: "Verweis")
    precondition(matches == [note] && none.isEmpty)
    let contents = try vault.read(note)
    precondition(contents == sample)
    let link = vault.openURL(note)
    let expected = "obsidian://open?vault=Mein%20Vault%20%2B%20%C3%84&file=Projekt%20A%2F%C3%84%20%2B%20A%26B.md"
    precondition(link?.absoluteString == expected, "Unexpected test URI: \(link?.absoluteString ?? "nil")")
    precondition(vault.openURL(note.decomposedStringWithCanonicalMapping)?.absoluteString == expected)
    precondition(vault.openURL(all[0])?.absoluteString == expected)
    for bad in ["../Außen/Extern.md", "/Extern.md", ".obsidian/Intern.md", "Link.md",
                "Projekt A/Sprung/Extern.md", "Text.txt", "Projekt A//Ä + A&B.md", "unsichtbar.md"] {
        precondition((try? vault.read(bad)) == nil)
        precondition(vault.openURL(bad) == nil)
    }

    let output = root.appendingPathComponent("TensorFold", isDirectory: true)
    try fm.createSymbolicLink(at: output, withDestinationURL: outside)
    precondition((try? vault.create(title: "Unsicher", text: "Blockieren")) == nil)
    let neighbors = try fm.contentsOfDirectory(atPath: outside.path)
    precondition(neighbors == ["Extern.md"])
    try fm.removeItem(at: output)

    let title = "../Äpfel #Test\\:/?\n🥝"
    let first = try vault.create(title: title, text: "Erste Fassung")
    let original = try Data(contentsOf: root.appendingPathComponent(first))
    let second = try vault.create(title: title, text: "Zweite Fassung")
    let after = try Data(contentsOf: root.appendingPathComponent(first))
    let secondText = try vault.read(second)
    precondition(first != second && original == after && secondText.contains("Zweite Fassung"))
    for path in [first, second] {
        precondition(path.hasPrefix("TensorFold/") && path.hasSuffix(".md"))
        precondition(path.split(separator: "/").count == 2 && !path.contains("..") && !path.contains("#"))
        precondition(vault.openURL(path) != nil)
    }
    precondition((try? vault.create(title: "Leer", text: " \n ")) == nil)
    precondition((try? vault.create(title: "Groß", text: String(repeating: "ä", count: 1_100_000))) == nil)
    let large = String(repeating: "a", count: 119_999) + "📎 unsichtbarer Schluss"
    try Data(large.utf8).write(to: root.appendingPathComponent("Lang.md"))
    let excerpt = try vault.read("Lang.md")
    precondition(excerpt.contains("gekürzt") && !excerpt.contains("Schluss") && !excerpt.contains("\u{fffd}"))
    try Data([0,1,2]).write(to: root.appendingPathComponent("Binär.md"))
    precondition((try? vault.read("Binär.md")) == nil)
    print("OBSIDIAN_TESTS_OK")
}
