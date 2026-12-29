import Foundation

func runModelTests() throws {
    let fm = FileManager.default
    let sandbox = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let root = sandbox.appendingPathComponent("Models", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: sandbox) }
    let empty = try ModelDiscovery.scan(root: root)
    precondition(empty.isEmpty && ModelDiscovery.preferred(in: empty, lastName: nil) == nil)

    func write(_ folder: URL, _ file: String, _ text: String = "stub") throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(file))
    }
    func pack(_ name: String, weights: String? = "model.safetensors") throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(folder, "config.json", #"{"model_type":"qwen4","vision_config":{}}"#)
        try write(folder, "tokenizer.json", "{}")
        if let weights { try write(folder, weights) }
        return folder
    }
    let first = try pack("A")
    let single = try ModelDiscovery.scan(root: root)
    precondition(single.count == 1 && single[0].name == "A" && !single[0].hasVisionShard)
    precondition(ModelDiscovery.preferred(in: single, lastName: "no longer installed")?.name == "A")
    precondition(ModelDiscovery.isRemovable(single[0], root: root),
                 "Expected safe child \(first.path) but got \(single[0].path.path)")
    let foreign = LocalModelInfo(id: "A", name: "A", path: root, totalBytes: 0, fileCount: 0, hasVisionShard: false)
    precondition(!ModelDiscovery.isRemovable(foreign, root: root))
    let nested = try pack("Imported/A", weights: "model.exl3")
    try write(nested, "vision-bf16.safetensors")
    let fit = try pack("B", weights: "weights.fitq")
    try write(fit, "fitq_manifest.json", #"{"meta":{"shards":[{"file":"weights.fitq","bytes":4}]}}"#)
    let direct = try pack("C", weights: "model.fitq")
    precondition(ModelDiscovery.inspect(folder: direct)?.fileCount == 3)
    let indexed = try pack("D", weights: "model-00001-of-00002.safetensors")
    precondition(ModelDiscovery.inspect(folder: indexed) == nil)
    try write(indexed, "model.safetensors.index.json", #"{"weight_map":{"x":"model-00001-of-00002.safetensors","y":"model-00002-of-00002.safetensors"}}"#)
    precondition(ModelDiscovery.inspect(folder: indexed) == nil)
    try write(indexed, "model-00002-of-00002.safetensors")
    precondition(ModelDiscovery.inspect(folder: indexed) != nil)
    let missing = try pack("NoWeights", weights: nil)
    let part = try pack("Unfinished")
    try write(part, "model.safetensors.part")
    let broken = try pack("Broken")
    try write(broken, "config.json", "bad json")
    let badFit = try pack("BadFit", weights: "weights.fitq")
    try write(badFit, "fitq_manifest.json", #"{"meta":{"shards":[{"file":"weights.fitq","bytes":400}]}}"#)
    _ = try pack("OnlyVision", weights: "vision-bf16.safetensors")
    _ = try pack("Unsupported", weights: "model.gguf")
    _ = try pack("Extra/Too/Deep")
    _ = try pack("Pending.part/Usable")
    let zero = try pack("Zero")
    try write(zero, "model.safetensors", "")
    try fm.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: first)
    try fm.createSymbolicLink(at: missing.appendingPathComponent("model.safetensors"),
                              withDestinationURL: first.appendingPathComponent("model.safetensors"))
    let all = try ModelDiscovery.scan(root: root)
    precondition(all.map(\.name) == ["A", "B", "C", "D", "Imported/A"])
    precondition(all[1].hasVisionShard && all[4].hasVisionShard)
    precondition(ModelDiscovery.isRemovable(all[4], root: root))
    precondition(!ModelDiscovery.isRemovable(all[4], root: sandbox))
    precondition(fm.fileExists(atPath: part.appendingPathComponent("model.safetensors.part").path))
    let old = Date(timeIntervalSince1970: 1_700_000_000)
    for model in all {
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: model.path.path)
    }
    precondition(ModelDiscovery.preferred(in: Array(all.reversed()), lastName: nil)?.name == "A")
    try fm.setAttributes([.modificationDate: old.addingTimeInterval(60)], ofItemAtPath: nested.path)
    precondition(ModelDiscovery.preferred(in: all, lastName: "gone")?.name == "Imported/A")
    precondition(ModelDiscovery.preferred(in: all, lastName: "B")?.name == "B")
    _ = try pack("A/Inner")
    precondition(!ModelDiscovery.isRemovable(single[0], root: root))
    let bytes = try ModelDiscovery.downloadSize([("model-1.safetensors", 100), ("config.json", 10)])
    precondition(bytes == 110)
    for name in ["", ".", "..", "/A", "A/B", "A\\B", "%2e%2e", "x\u{0}y", "weights.part", "file?x"] {
        precondition(!ModelDiscovery.validComponent(name))
    }
    precondition((try? ModelDiscovery.downloadSize([("a", 1), ("A", 2)])) == nil)
    precondition((try? ModelDiscovery.downloadSize([("a", 1), ("b", UInt64.max)])) == nil)
    precondition((try? ModelDiscovery.downloadDirectory(root: root, name: "Link")) == nil)
    precondition((try? ModelDiscovery.downloadTarget(in: missing, name: "model.safetensors")) == nil)
    let packDir = try ModelDiscovery.downloadDirectory(root: root, name: "Test-2.0")
    let normal = try ModelDiscovery.downloadTarget(in: packDir, name: "config.json")
    precondition(normal.lastPathComponent == "config.json")
    try fm.createSymbolicLink(at: normal.appendingPathExtension("part"), withDestinationURL: first)
    precondition((try? ModelDiscovery.downloadTarget(in: packDir, name: "config.json")) == nil)
    let gg = root.appendingPathComponent("Mini.gguf")
    var sampleGGUF = Data(repeating: 0, count: 2048)
    sampleGGUF.replaceSubrange(0..<4, with: "GGUF".utf8)
    sampleGGUF[4] = 3
    sampleGGUF[8] = 10
    try sampleGGUF.write(to: gg)
    try sampleGGUF.write(to: root.appendingPathComponent("Mini-00001-of-00002.gguf"))
    try sampleGGUF.write(to: root.appendingPathComponent("mmproj-test.gguf"))
    try Data(repeating: 0, count: 2048).write(to: root.appendingPathComponent("bad.gguf"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("Linked.gguf"), withDestinationURL: gg)
    let ggModels = try ModelDiscovery.scan(root: root).filter { $0.isGGUF }
    precondition(ggModels.count == 1 && ggModels[0].name == "Mini.gguf")
    precondition(ModelDiscovery.isRemovable(ggModels[0], root: root))
    precondition(ModelDiscovery.inspect(folder: gg)?.isGGUF == true)
    print("MODEL_TESTS_OK")
}
