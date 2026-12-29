import Foundation

struct TableData {
    enum Separator: String, CaseIterable {
        case automatic = "Automatisch"
        case comma = "Komma"
        case semicolon = "Semikolon"
        case tab = "Tabulator"

        var byte: UInt8 {
            switch self {
            case .comma: return 44
            case .semicolon: return 59
            case .tab: return 9
            case .automatic: return 0
            }
        }
    }

    enum NumberStyle: String, CaseIterable {
        case automatic = "Automatisch"
        case german = "1.234,56"
        case english = "1,234.56"
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    struct Point: Identifiable {
        let id: Int
        let label: String
        let value: Double
    }

    struct Series {
        let points: [Point]
        let total: Double
        let mean: Double
        let skipped: Int
    }

    let names: [String]
    let separator: Separator
    let numeric: [Int]
    let rows: [[String]]
    private let parsed: [Int: [Double?]]

    init(text: String, separator choice: Separator = .automatic,
         header: Bool = true, numbers: NumberStyle = .automatic) throws {
        guard text.utf8.count <= 250_000 else { throw Problem("Bitte verwende höchstens 250.000 Byte Tabellentext.") }
        guard !text.utf8.contains(0) else { throw Problem("Die Eingabe enthält Binärdaten.") }
        let bytes = Array(text.drop(while: { $0 == "\u{FEFF}" }).utf8)
        let delimiter = choice == .automatic ? Self.detect(bytes) : choice
        var raw = try Self.parse(bytes, separator: delimiter.byte)
        guard !raw.isEmpty else { throw Problem("Füge zuerst eine Tabelle ein.") }
        let first = raw[0]
        if header { raw.removeFirst() }
        guard !raw.isEmpty else { throw Problem("Datenzeilen fehlen. Prüfe, ob deine Tabelle eine Kopfzeile hat.") }
        guard raw.allSatisfy({ $0.count == first.count }) else {
            throw Problem("Die Zeilen haben unterschiedlich viele Spalten. Prüfe Trennzeichen und Anführungszeichen.")
        }
        var values: [Int: [Double?]] = [:]
        for col in first.indices {
            let column = raw.map { $0[col] }
            var style = numbers
            if style == .automatic {
                // A comma-only fraction or a trailing decimal comma after a group identifies German notation.
                let german = column.contains { value in
                    guard let comma = value.lastIndex(of: ",") else { return false }
                    return (value.lastIndex(of: ".").map { $0 < comma } ?? true) &&
                           Self.number(value, style: .german) != nil
                }
                let english = column.contains { value in
                    guard let dot = value.lastIndex(of: "."), let comma = value.lastIndex(of: ",") else { return false }
                    return dot > comma && Self.number(value, style: .english) != nil
                }
                if german && !english { style = .german }
                else if english && !german { style = .english }
            }
            let parsed = column.map { Self.number($0, style: style) }
            if parsed.contains(where: { $0 != nil }) { values[col] = parsed }
        }
        guard !values.isEmpty else { throw Problem("Keine Zahlen gefunden. Prüfe Zahlenformat, Trennzeichen und Kopfzeile.") }
        names = first.indices.map { index in
            let name = String(first[index].prefix(80))
            return header && !name.isEmpty ? name : "Spalte \(index + 1)"
        }
        separator = delimiter
        numeric = values.keys.sorted()
        rows = raw
        parsed = values
    }

    func series(value: Int, label: Int) -> Series {
        var points = [Point]()
        var total = 0.0
        var correction = 0.0
        if let column = parsed[value] {
            for (index, item) in column.enumerated() {
                guard let number = item else { continue }
                let title = names.indices.contains(label) ? rows[index][label] : ""
                points.append(Point(id: index, label: title.isEmpty ? String(index + 1) : String(title.prefix(80)), value: number))
                let sum = total + number
                if abs(total) >= abs(number) { correction += (total - sum) + number }
                else { correction += (number - sum) + total }
                total = sum
            }
        }
        total += correction
        return Series(points: points, total: total, mean: points.isEmpty ? 0 : total / Double(points.count),
                      skipped: rows.count - points.count)
    }

    static func number(_ input: String, style: NumberStyle) -> Double? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
            .replacingOccurrences(of: "−", with: "-")
        guard !text.isEmpty, text.utf8.count < 128 else { return nil }
        let negative = text.first == "-"
        if negative || text.first == "+" { text.removeFirst() }
        let decimal: Character
        switch style {
        case .german: decimal = ","
        case .english: decimal = "."
        case .automatic:
            if let comma = text.lastIndex(of: ",") {
                decimal = (text.lastIndex(of: ".").map { $0 > comma } ?? false) ? "." : ","
            } else { decimal = "." }
        }
        let group: Character = decimal == "," ? "." : ","
        let parts = text.split(separator: decimal, omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        func digits(_ s: Substring) -> Bool { !s.isEmpty && s.utf8.allSatisfy { (48...57).contains($0) } }
        let groups = parts[0].split(separator: parts[0].contains(" ") ? " " : group, omittingEmptySubsequences: false)
        guard groups.allSatisfy(digits), groups.count <= 1 ||
                (groups[0].count <= 3 && groups.dropFirst().allSatisfy { $0.count == 3 }) else { return nil }
        var canonical = groups.map { String($0) }.joined(separator: "")
        if parts.count == 2 {
            guard digits(parts[1]) else { return nil }
            canonical += "." + String(parts[1])
        }
        guard let value = Double(canonical), value.isFinite, value <= 1e100 else { return nil }
        return negative ? -value : value
    }

    private static func detect(_ data: [UInt8]) -> Separator {
        var quoted = false
        var counts: [UInt8: Int] = [:]
        for byte in data {
            if byte == 34 { quoted.toggle() }
            if quoted { continue }
            if byte == 10 || byte == 13 {
                if counts.isEmpty { continue }
                break
            }
            if byte == 9 || byte == 59 || byte == 44 { counts[byte, default: 0] += 1 }
        }
        if counts[9] != nil { return .tab }
        if counts[59] != nil { return .semicolon }
        return .comma
    }

    private static func parse(_ data: [UInt8], separator: UInt8) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field: [UInt8] = []
        var quoted = false
        var closed = false
        var i = 0
        var cells = 0
        while i <= data.count {
            let end = i == data.count
            let byte: UInt8 = end ? 10 : data[i]
            i += 1
            if quoted {
                if end { throw Problem("Eine Zelle hat kein schließendes Anführungszeichen.") }
                if byte == 34 {
                    if i < data.count && data[i] == 34 { field.append(34); i += 1 }
                    else { quoted = false; closed = true }
                } else { field.append(byte) }
                continue
            }
            if byte == separator || byte == 10 || byte == 13 {
                row.append(String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                field.removeAll(keepingCapacity: true)
                closed = false
                guard row.count <= 64 else { throw Problem("Die Tabelle hat mehr als 64 Spalten.") }
                if byte != separator {
                    if row.count > 1 || !row[0].isEmpty {
                        cells += row.count
                        guard rows.count < 5001, cells <= 100_000 else { throw Problem("Wähle einen Ausschnitt mit höchstens 5.000 Zeilen und 100.000 Zellen.") }
                        rows.append(row)
                    }
                    row.removeAll(keepingCapacity: true)
                    if byte == 13 && i < data.count && data[i] == 10 { i += 1 }
                }
            } else if byte == 34 && field.isEmpty && !closed {
                quoted = true
            } else if closed {
                if byte != 32 { throw Problem("Nach einer zitierten Zelle fehlt ein Trennzeichen.") }
            } else {
                field.append(byte)
            }
        }
        return rows
    }
}
