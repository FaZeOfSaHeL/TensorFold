import Foundation

/// CPU-only inference over the bundled 4-bit public Model2Vec weights.
/// Vectors derived from the user's text exist only in the working set.
struct SemanticMemory: Sendable {
    static let minimum: Float = 0.32
    static let shared: SemanticMemory? = {
        #if os(macOS)
        let file = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("Memory.vec")
        #else
        guard let file = Bundle.main.url(forResource: "Memory", withExtension: "vec") else { return nil }
        #endif
        return try? SemanticMemory(contentsOf: file)
    }()
    private let data: Data
    private let rows: [String: Int]
    private static let common = Set("""
    das dem den des der die ich wir ihr du mein meine meiner meinem meinen unser unsere was wer wo wie wofür welcher welche welches wann warum bei mir mit bitte als und oder ein eine einen einer eines zu über ist sind war habe hat steht für auf im am von zum zur in mal mich noch kann kannst gibt es finde suche dazu notiz notizen zeigen zeige erklär wissen
    the i we you it be my a your our of to about when where who how do does is and or are what this for at from on in an that with can please find search note notes show
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    init(contentsOf file: URL) throws {
        let bytes = try Data(contentsOf: file, options: [.mappedIfSafe])
        guard bytes.count >= 16, bytes.starts(with: "TFMVEC1\n".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        func number(_ offset: Int) -> Int {
            bytes.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        let end = 16 + number(8), count = number(12)
        guard count >= 400_000, end + count * 136 == bytes.count else { throw CocoaError(.fileReadCorruptFile) }
        var offsets = [String: Int](minimumCapacity: count)
        var start = 16, index = 0
        for i in 16...end where i == end || bytes[i] == 10 {
            let key = String(decoding: bytes[start..<i], as: UTF8.self)
            offsets[key] = end + index * 136
            start = i + 1
            index += 1
        }
        guard index == count else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
        rows = offsets
    }

    private func scalar(_ offset: Int) -> Float {
        data.withUnsafeBytes { Float(bitPattern: UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }

    private func pieces(_ word: String) -> [Int] {
        if let off = rows["▁" + word] { return [off] }
        let chars = Array(word)
        guard (1...48).contains(chars.count) else { return [] }
        var scores = [Float](repeating: -.infinity, count: chars.count + 1)
        var paths = [[Int]](repeating: [], count: scores.count)
        scores[0] = 0
        for i in chars.indices {
            var key = i == 0 ? "▁" : ""
            for j in i..<min(i + 24, chars.count) {
                key.append(chars[j])
                let offset = rows[key] ?? (i == j ? rows[String(chars[i])] : nil)
                if offset == nil && i != j { continue }
                let candidate = scores[i] + (offset.map { scalar($0) } ?? -32)
                if candidate > scores[j + 1] {
                    scores[j + 1] = candidate
                    paths[j + 1] = paths[i] + (offset.map { [$0] } ?? [])
                }
            }
        }
        return paths[chars.count]
    }

    func embed(_ text: String) -> [Float]? {
        let normalized = String(text.prefix(4096)).precomposedStringWithCompatibilityMapping.lowercased()
        var counts = [String: Int]()
        for token in normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let word = String(token)
            if Self.common.contains(word) || word.count > 80 || (word.count >= 5 && word.allSatisfy(\.isNumber)) { continue }
            counts[word] = min(3, (counts[word] ?? 0) + 1)
            if counts.count >= 180 { break }
        }
        var vector = [Float](repeating: 0, count: 256)
        for (word, count) in counts {
            let ids = pieces(word)
            if ids.count > 10 { continue }
            for off in ids {
                let scale = scalar(off + 4) * sqrtf(Float(count) / Float(ids.count))
                data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                    for i in 0..<128 {
                        let byte = Int(buffer[off + 8 + i])
                        vector[2 * i] += Float((byte & 15) - 7) * scale
                        vector[2 * i + 1] += Float((byte >> 4) - 7) * scale
                    }
                }
            }
        }
        let norm = sqrtf(vector.reduce(Float(0)) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 1e-10 else { return nil }
        return vector.map { $0 / norm }
    }

    // Separately licensed OpenThesaurus noun groups, packaged as a local
    // text asset. They only affect retrieval. Never expand a web query.
    private struct NounGroups: Sendable {
        var groups = [[String]]()
        var reverse = [String: [Int]]()
        init() {
            #if os(macOS)
            let url = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("OpenThesaurus.txt")
            #else
            guard let url = Bundle.main.url(forResource: "OpenThesaurus", withExtension: "txt") else { return }
            #endif
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let group = line.split(separator: " ").map(String.init)
                guard (2...25).contains(group.count) else { continue }
                let index = groups.count
                groups.append(group)
                for word in group { reverse[word, default: []].append(index) }
            }
        }
    }
    private static let nouns = NounGroups()
    private static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "ae", with: "a")
            .replacingOccurrences(of: "oe", with: "o")
            .replacingOccurrences(of: "ue", with: "u")
    }

    static func alternatives(_ query: String) -> [String: Bool] {
        let terms = String(query.prefix(3200)).lowercased().split { !$0.isLetter }
            .filter { (4...31).contains($0.count) && !common.contains(String($0)) }.map(String.init)
        var matches = [String: Bool]()
        let keys = Set(terms)
        for word in terms {
            guard let groups = nouns.reverse[word], groups.count <= 3 else { continue }
            for group in groups {
                for alt in nouns.groups[group] where !keys.contains(alt) && !common.contains(alt) {
                    let token = " " + plain(alt) + " "
                    let clear = groups.count == 1 && (nouns.reverse[alt]?.count ?? 6) <= 5
                    matches[token] = clear || matches[token] == true
                    if matches.count >= 42 { return matches }
                }
            }
        }
        return matches
    }

    static func score(_ value: Float, alternatives: [String: Bool], text: String, normalized: Bool = false) -> Float {
        guard !alternatives.isEmpty, value < 0.50 else { return value }
        let body = normalized ? text : " " + plain(String(text.prefix(4096)))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ") + " "
        var found = 0, strong = false
        for (word, clear) in alternatives where body.contains(word) {
            found += 1
            if found >= 2 { return max(value, 0.46) }
            if clear { strong = true }
        }
        if strong { return max(value, 0.365) }
        return found > 0 && value >= 0.18 ? max(value, 0.33) : value
    }

    static func cosine(_ a: [Float]?, _ b: [Float]?) -> Float {
        guard let a, let b, a.count == 256, b.count == a.count else { return 0 }
        var sum: Float = 0
        for i in a.indices { sum += a[i] * b[i] }
        return sum
    }
}
