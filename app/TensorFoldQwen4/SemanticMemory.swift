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

    static func cosine(_ a: [Float]?, _ b: [Float]?) -> Float {
        guard let a, let b, a.count == 256, b.count == a.count else { return 0 }
        var sum: Float = 0
        for i in a.indices { sum += a[i] * b[i] }
        return sum
    }
}
