import Foundation

func runFolderTests() throws {
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent("TensorFoldFolder-" + UUID().uuidString, isDirectory: true)
    let selected = temp.appendingPathComponent("Ordner", isDirectory: true)
    let part = selected.appendingPathComponent("Daten", isDirectory: true)
    try fm.createDirectory(at: part, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    let file = part.appendingPathComponent("Text.txt")
    try Data("Beispiel".utf8).write(to: file)
    try Data("Privat".utf8).write(to: selected.appendingPathComponent(".versteckt"))
    let outside = temp.appendingPathComponent("Extern.txt")
    try Data("Andere Datei".utf8).write(to: outside)
    try fm.createSymbolicLink(at: selected.appendingPathComponent("Link"), withDestinationURL: outside)

    let grant = DeviceFolder(root: selected)
    let root = try grant.contents([])
    precondition(root.entries.count == 1 && root.entries[0].name == "Daten" && root.entries[0].directory)
    let folder = try grant.contents(["Daten"])
    precondition(folder.entries.count == 1 && folder.entries[0].name == "Text.txt" && !folder.entries[0].directory)
    let valid = try grant.checked(["Daten", "Text.txt"], directory: false)
    let data = try Data(contentsOf: valid)
    precondition(data == Data("Beispiel".utf8))
    for parts in [["Link"], [".versteckt"], ["..", "Extern.txt"], ["Daten/Text.txt"], ["Daten"], [""], ["."]] {
        precondition((try? grant.checked(parts, directory: false)) == nil)
    }
    precondition((try? grant.checked(["Daten", "Text.txt"], directory: true)) == nil)
    print("DEVICE_FOLDER_TESTS_OK")
}
