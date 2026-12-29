import Foundation
import Compression
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Read only selected ZIP members into bounded memory. Never unpack paths to disk.
enum OfficeReader {
    private enum Problem: LocalizedError {
        case invalid, oversized, empty
        var errorDescription: String? {
            switch self {
            case .invalid: return "Die Datei ist beschädigt, verschlüsselt oder verwendet ein nicht unterstütztes Format."
            case .oversized: return "Die entpackte Datei überschreitet die lokale Größenbegrenzung."
            case .empty: return "Es wurde kein lesbarer Text gefunden."
            }
        }
    }

    private struct Entry {
        let name: String
        let method: Int
        let offset: Int
        let storedSize: Int
        let size: Int
        let checksum: Int
    }
    private static let maxText = 120_000
    private static let maxEntry = 8 * 1024 * 1024
    private static let textExtensions: Set<String> = [
        "txt", "md", "csv", "tsv", "json", "html", "xml", "swift", "h", "c", "cpp",
        "m", "py", "js", "ts", "css", "yaml", "yml", "log", "sql", "java", "kt", "toml"
    ]

    static func text(from data: Data, ext: String) throws -> String {
        guard ["zip", "docx", "xlsx"].contains(ext), data.count >= 22 else { throw Problem.invalid }
        guard data.count <= 64 * 1024 * 1024 else { throw Problem.oversized }
        let bytes = data.startIndex == 0 ? data : Data(data)
        let entries = try directory(in: bytes)
        var remaining = 20 * 1024 * 1024
        func read(_ entry: Entry) throws -> Data {
            guard entry.size <= maxEntry, entry.size <= remaining else { throw Problem.oversized }
            remaining -= entry.size
            return try unpack(entry, in: bytes)
        }
        var result = ""
        if ext == "docx" {
            guard let doc = entries.first(where: { $0.name == "word/document.xml" }) else { throw Problem.invalid }
            result = try XMLText.parse(read(doc), mode: .word).text
        } else if ext == "xlsx" {
            var shared: [String] = []
            if let strings = entries.first(where: { $0.name == "xl/sharedStrings.xml" }) {
                shared = try XMLText.parse(read(strings), mode: .strings).strings
            }
            let sheets = entries.filter {
                $0.name.hasPrefix("xl/worksheets/sheet") && $0.name.hasSuffix(".xml")
            }.sorted { $0.name.compare($1.name, options: .numeric) == .orderedAscending }
            for sheet in sheets {
                let xml = try XMLText.parse(read(sheet), mode: .sheet, shared: shared)
                if !xml.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result += "[\(sheet.name)]\n" + xml.text + "\n"
                }
                if result.count > maxText { break }
            }
        } else {
            for entry in entries {
                guard textExtensions.contains((entry.name as NSString).pathExtension.lowercased()),
                      entry.size > 0 else { continue }
                let contents = try read(entry)
                guard let text = String(data: contents, encoding: .utf8), !text.contains("\0") else { continue }
                result += "[\(entry.name)]\n" + String(text.prefix(maxText + 1)) + "\n"
                if result.count > maxText { break }
            }
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem.empty }
        // The importer can mark the result as truncated by checking for the extra character.
        return String(trimmed.prefix(maxText + 1))
    }

    private static func directory(in data: Data) throws -> [Entry] {
        func u16(_ i: Int) -> Int { Int(data[i]) | (Int(data[i + 1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
        guard let end = stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1)
            .first(where: { u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == data.count }),
              u32(end + 4) == 0, u16(end + 8) == u16(end + 10) else { throw Problem.invalid }
        let count = u16(end + 10)
        guard count <= 2_000 else { throw Problem.oversized }
        let start = u32(end + 16)
        guard start + u32(end + 12) == end else { throw Problem.invalid }
        var cursor = start
        var entries: [Entry] = []
        var names = Set<String>()
        for _ in 0..<count {
            guard cursor + 46 <= end, u32(cursor) == 0x02014b50, u16(cursor + 34) == 0,
                  u16(cursor + 8) & 1 == 0 else { throw Problem.invalid }
            let nameLength = u16(cursor + 28)
            let next = cursor + 46 + nameLength + u16(cursor + 30) + u16(cursor + 32)
            guard next <= end, nameLength > 0, nameLength <= 1024 else { throw Problem.invalid }
            let encodedName = data[(cursor + 46)..<(cursor + 46 + nameLength)]
            guard let name = String(data: encodedName, encoding: .utf8), !name.hasPrefix("/"),
                  !name.contains("\\"), !name.contains("\0"), !name.split(separator: "/").contains(".."),
                  names.insert(name).inserted else { throw Problem.invalid }
            let local = u32(cursor + 42)
            let method = u16(cursor + 10)
            let storedSize = u32(cursor + 20)
            guard local + 30 <= start, u32(local) == 0x04034b50, u16(local + 6) & 1 == 0,
                  u16(local + 8) == method, u16(local + 26) == nameLength else { throw Problem.invalid }
            let offset = local + 30 + nameLength + u16(local + 28)
            guard offset + storedSize <= start, data[(local + 30)..<(local + 30 + nameLength)] == encodedName
                else { throw Problem.invalid }
            entries.append(Entry(name: name, method: method, offset: offset, storedSize: storedSize,
                                 size: u32(cursor + 24), checksum: u32(cursor + 16)))
            cursor = next
        }
        guard cursor == end else { throw Problem.invalid }
        return entries
    }

    private static let crcTable: [UInt32] = (0..<256).map { i in
        var v = UInt32(i)
        for _ in 0..<8 { v = (v >> 1) ^ ((v & 1) == 0 ? 0 : 0xedb88320) }
        return v
    }

    private static func unpack(_ entry: Entry, in data: Data) throws -> Data {
        let packed = data[entry.offset..<(entry.offset + entry.storedSize)]
        let result: Data
        switch entry.method {
        case 0:
            guard entry.size == entry.storedSize else { throw Problem.invalid }
            result = Data(packed)
        case 8:
            guard entry.storedSize > 0, entry.size > 0 else { throw Problem.invalid }
            var buffer = [UInt8](repeating: 0, count: entry.size + 1)
            let written = packed.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                guard let src = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(&buffer, entry.size + 1, src, entry.storedSize, nil, COMPRESSION_ZLIB)
            }
            guard written == entry.size else { throw Problem.invalid }
            result = Data(buffer.prefix(written))
        default: throw Problem.invalid
        }
        var crc = UInt32.max
        for byte in result { crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 255)] }
        guard Int(~crc) == entry.checksum else { throw Problem.invalid }
        return result
    }

    private final class XMLText: NSObject, XMLParserDelegate {
        enum Mode { case word, strings, sheet }
        private let mode: Mode
        private let shared: [String]
        private(set) var text = ""
        private(set) var strings: [String] = []
        private var value = ""
        private var address = ""
        private var sharedIndex = false
        private var collecting = false
        private var depth = 0
        private var overflow = false
        private var textBytes = 0

        private init(mode: Mode, shared: [String]) {
            self.mode = mode
            self.shared = shared
        }

        static func parse(_ data: Data, mode: Mode, shared: [String] = []) throws -> XMLText {
            guard let source = String(data: data, encoding: .utf8), !source.contains("\0"),
                  !source.contains("<!DOCTYPE"), !source.contains("<!ENTITY") else { throw Problem.invalid }
            let parser = XMLParser(data: data)
            let delegate = XMLText(mode: mode, shared: shared)
            parser.delegate = delegate
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            let success = parser.parse()
            if delegate.overflow { throw Problem.oversized }
            guard success else { throw Problem.invalid }
            return delegate
        }

        private func append(_ chunk: String) {
            guard textBytes < 512_000 else { return }
            let bounded = String(chunk.prefix(maxText + 1))
            text += bounded
            textBytes += bounded.utf8.count
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributesDict: [String: String] = [:]) {
            depth += 1
            if depth > 80 { overflow = true; parser.abortParsing(); return }
            if mode == .sheet && name == "c" {
                value = ""
                address = String((attributesDict["r"] ?? "").prefix(20))
                sharedIndex = attributesDict["t"] == "s"
            }
            if mode == .strings && name == "si" { value = "" }
            if name == "t" || (mode == .sheet && name == "v") { collecting = true }
            if mode == .word && name == "tab" { append("\t") }
            if mode == .word && name == "br" { append("\n") }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard collecting else { return }
            if mode == .word { append(string) } else { value += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            depth -= 1
            if name == "t" || name == "v" { collecting = false }
            switch mode {
            case .word:
                if name == "p" { append("\n") }
            case .strings:
                if name == "si" {
                    guard strings.count < 100_000 else { overflow = true; parser.abortParsing(); return }
                    strings.append(value)
                }
            case .sheet:
                if name == "row" { append("\n") }
                if name == "c" && textBytes < 512_000 {
                    if sharedIndex, let index = Int(value), shared.indices.contains(index) { value = shared[index] }
                    if !value.isEmpty { append((address.isEmpty ? "" : address + "=") + value + "\t") }
                }
            }
        }
    }
}
