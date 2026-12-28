import Foundation

/// Only text is replayed. Keep the original question even when an attachment is large.
enum HistoryContext {
    static func acceptReplacement(completed: Bool, content: String) -> Bool {
        completed && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    struct Entry {
        let role: String
        let content: String
        var attachmentTitle: String? = nil
        var attachedText: String? = nil

        func body(limit: Int) -> String {
            guard limit > 0 else { return "" }
            let marker = "\n…[truncated]"
            if content.count > limit {
                if limit <= marker.count { return String(content.prefix(limit)) }
                return String(content.prefix(limit - marker.count)) + marker
            }
            let title = attachmentTitle ?? "document"
            guard let text = attachedText, !text.isEmpty else {
                let missing = "\n[Attachment unavailable: \(title)]"
                return attachmentTitle != nil && content.count + missing.count <= limit
                    ? content + missing : content
            }
            let heading = "\n\n[Attached file: \(title)]\n"
            let room = limit - content.count - heading.count
            if text.count <= room { return content + heading + text }
            if room > marker.count {
                return content + heading + String(text.prefix(room - marker.count)) + marker
            }
            return content.count + marker.count <= limit ? content + marker : content
        }
    }

    struct Batch {
        let transcript: String
        /// Exclusive index of the last turn actually included in the transcript.
        let end: Int
    }

    /// Walk complete turns. A partial saved turn is kept as a standalone entry.
    private static func turns(_ entries: [Entry], from start: Int) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var i = (0...entries.count).contains(start) ? start : 0
        while i < entries.count {
            let paired = entries[i].role == "user" && i + 1 < entries.count && entries[i + 1].role == "assistant"
            let end = i + (paired ? 2 : 1)
            result.append(i..<end)
            i = end
        }
        return result
    }

    /// Work forward from the cursor. Never discard an existing summary or skip a turn
    /// to fit a more recent one. Leave at least the latest exchange intact.
    static func batch(_ entries: [Entry], from start: Int, summary: String, keepTail: Int, limit: Int) -> Batch? {
        let ranges = turns(entries, from: start)
        guard ranges.count > 1, let first = ranges.first else { return nil }
        var transcript = summary.isEmpty ? "" : "Existing summary:\n\(summary)"
        let endLimit = max(first.upperBound, entries.count - max(keepTail, 0))
        // Fit a full first pair, then defer subsequent turns if they no longer fit.
        let overhead = (transcript.isEmpty ? 0 : transcript.count + 2) + "User: \n\nAssistant: ".count
        let perMessage = min(2400, (limit - overhead) / 2)
        guard perMessage >= 32 else { return nil }
        var end = first.lowerBound
        for range in ranges.dropLast() {
            guard range.upperBound <= endLimit else { break }
            let separator = transcript.isEmpty ? "" : "\n\n"
            let room = limit - transcript.count - separator.count
            guard room > 0 else { break }
            let block = entries[range].map { entry in
                let label = entry.role == "user" ? "User" : "Assistant"
                return "\(label): \(entry.body(limit: perMessage))"
            }.joined(separator: "\n\n")
            guard block.count <= room else { break }
            transcript += separator + block
            end = range.upperBound
        }
        return end > first.lowerBound ? Batch(transcript: transcript, end: end) : nil
    }

    /// Take the newest complete turns that fit, then restore chronological order.
    static func replay(_ entries: [Entry], from start: Int, limit: Int) -> String {
        let user = "<|im_start|>user\n"
        let assistant = "<|im_start|>assistant\n<think>\n\n</think>\n\n"
        let suffix = "<|im_end|>\n"
        let perMessage = (limit - user.count - assistant.count - 2 * suffix.count) / 2
        guard perMessage > 0 else { return "" }
        var kept: [String] = []
        var room = limit
        for range in turns(entries, from: start).reversed() {
            let block = entries[range].map { entry in
                (entry.role == "user" ? user : assistant) + entry.body(limit: perMessage) + suffix
            }.joined()
            guard block.count <= room else { break }
            kept.append(block)
            room -= block.count
        }
        return kept.reversed().joined()
    }
}
