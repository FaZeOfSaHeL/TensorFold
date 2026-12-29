import Foundation
#if os(iOS)
import NaturalLanguage
#endif

struct AssistantPreset: Identifiable, Codable {
    var id = UUID()
    let name: String
    let instructions: String
}

struct PersonalNote: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var project: String?
    var permanent: Bool
}

struct PersonalSettings: Codable {
    var name = "TensorFold"
    var instructions = ""
    var notes = [PersonalNote]()
    var useNotes = true
    var useSimilarity: Bool?
    var presets: [AssistantPreset]?
    var disabledTools = Set<String>()
    var favorites = Set<String>()
    var energy = "Automatisch"
    var notify = false

    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }.map(String.init))
    }

    func related(_ query: String, project: String?) -> Set<UUID> {
        #if os(iOS)
        guard useNotes, useSimilarity != false, !notes.isEmpty, query.count >= 3 else { return [] }
        let question = String(query.prefix(350))
        if let memory = SemanticMemory.shared, let vector = memory.embed(question) {
            let synonyms = SemanticMemory.alternatives(question)
            var ranked = [(UUID, Float)]()
            for item in notes where !item.permanent && (item.project == nil || item.project == project) {
                guard !Task.isCancelled else { return [] }
                let score = SemanticMemory.score(SemanticMemory.cosine(vector, memory.embed(item.text)), alternatives: synonyms, text: item.text)
                if score >= SemanticMemory.minimum { ranked.append((item.id, score)) }
            }
            return Set(ranked.sorted { $0.1 > $1.1 }.prefix(8).map { $0.0 })
        }
        let language = NLLanguageRecognizer.dominantLanguage(for: question) ?? .german
        guard let embedding = NLEmbedding.sentenceEmbedding(for: language) else { return [] }
        var result = Set<UUID>()
        for note in notes.lazy.filter({ !$0.permanent && ($0.project == nil || $0.project == project) }).prefix(64) {
            if embedding.distance(between: question, and: String(note.text.prefix(350))) < 0.32 {
                result.insert(note.id)
            }
        }
        return result
        #else
        return []
        #endif
    }

    func context(_ query: String, project: String?, similar: Set<UUID> = []) -> String {
        var result = "Du heißt \(name.prefix(60)). Antworte in der Sprache der Frage, standardmäßig auf Deutsch. \(instructions.prefix(1200))"
        guard useNotes else { return result }
        let words = Self.words(query)
        let relevant = notes.enumerated().compactMap { index, note -> (Int, Int, String)? in
            guard note.project == nil || note.project == project else { return nil }
            let score = note.permanent ? Int.max : words.intersection(Self.words(note.text)).count + (similar.contains(note.id) ? 1 : 0)
            return score > 0 ? (score, index, note.text) : nil
        }.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }
        let facts = relevant.prefix(8).map { String($0.2.prefix(480)) }.joined(separator: "\n")
        if !facts.isEmpty { result += "\nPersönliche Notizen als Hintergrundwissen:\n\(facts.prefix(1600))" }
        return result
    }

    func outputCap(_ requested: UInt32, hot: Bool, low: Bool) -> UInt32 {
        if hot { return min(requested, 384) }
        if energy == "Sparsam" || (energy == "Automatisch" && low) { return min(requested, 768) }
        return requested
    }
}

struct PendingPrompt: Identifiable, Codable, Equatable {
    enum Stage: String, Codable { case waiting, running, interrupted }
    var id = UUID()
    var thread: UUID
    var text: String
    var route: String
    var search: String
    var stage = Stage.waiting
}

struct PromptQueue: Codable {
    var items = [PendingPrompt]()
    var paused = false
    mutating func recover() {
        if !items.isEmpty { paused = true }
        for i in items.indices where items[i].stage == .running { items[i].stage = .interrupted }
    }
    func next(thread: UUID, route: String) -> PendingPrompt? {
        guard !paused, !items.contains(where: { $0.stage == .running }) else { return nil }
        return items.first { $0.thread == thread && $0.route == route && $0.stage == .waiting }
    }
    mutating func finish(_ id: UUID, success: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if success { items.remove(at: i) }
        else { items[i].stage = .interrupted; paused = true }
    }
}

enum AssistantFiles {
    static func url(_ file: String) throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return root.appendingPathComponent(file + ".json")
    }
    static func read<T: Decodable>(_ file: String, fallback: T) throws -> T {
        let path = try url(file)
        if !FileManager.default.fileExists(atPath: path.path) { return fallback }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: path))
    }
    static func write<T: Encodable>(_ value: T, file: String) throws {
        let data = try JSONEncoder().encode(value)
        #if os(iOS)
        try data.write(to: url(file), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url(file), options: .atomic)
        #endif
    }
}
