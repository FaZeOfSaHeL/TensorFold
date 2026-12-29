import Foundation
import UIKit
import PDFKit

enum DocumentExtractor {
    static func extract(from url: URL, maxChars: Int = 120_000) -> AttachedDocument? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let filename = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return nil }
            let pages = doc.pageCount
            var chunks: [String] = []
            var total = 0
            var truncated = false
            for idx in 0..<pages {
                guard let page = doc.page(at: idx), let raw = page.string else { continue }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                let piece = pages > 1 ? "[Page \(idx + 1)]\n\(trimmed)" : trimmed
                if total + piece.count > maxChars {
                    let remaining = max(0, maxChars - total)
                    if remaining > 0 {
                        chunks.append(String(piece.prefix(remaining)))
                    }
                    truncated = true
                    break
                }
                chunks.append(piece)
                total += piece.count + 2
            }
            let combined = chunks.joined(separator: "\n\n")
            guard !combined.isEmpty else { return nil }
            return AttachedDocument(filename: filename, text: combined, pageCount: pages, wasTruncated: truncated)
        }

        guard let data = try? Data(contentsOf: url) else { return nil }
        let rawText = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count > maxChars {
            return AttachedDocument(
                filename: filename,
                text: String(cleaned.prefix(maxChars)),
                pageCount: nil,
                wasTruncated: true
            )
        }
        return AttachedDocument(filename: filename, text: cleaned, pageCount: nil, wasTruncated: false)
    }
}

extension ChatStore {
    func saveImage(_ image: UIImage, messageId: UUID) throws -> String {
        guard let data = image.jpegData(compressionQuality: 0.82) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return try storeImageData(data, messageId: messageId)
    }

    func loadImage(named filename: String?, messageId: UUID) -> UIImage? {
        guard let filename, filename == Self.imageName(messageId) else { return nil }
        return UIImage(contentsOfFile: imagesDir.appendingPathComponent(filename).path)
    }

    static func deriveTitle(from messages: [ChatMessage]) -> String {
        guard let first = messages.first(where: { $0.role == "user" }) else {
            return "Neuer Chat"
        }
        let cleaned = first.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return first.image != nil ? "Fotochat" : (first.attachmentTitle ?? "Neuer Chat")
        }
        if cleaned.count <= 48 { return cleaned }
        return String(cleaned.prefix(48)) + "..."
    }
}
