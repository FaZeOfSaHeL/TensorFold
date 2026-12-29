import Foundation

/// Public input is deliberately the only source of outgoing query text.
/// Never add a model answer, URL supplied by a page, history or a private note.
enum DeepResearch {
    static func terms(_ text: String) -> [String] {
        let ignored = Set("aber auch bei der den die das dem ein eine einer und oder mit sind wie gibt über was aus für von hat zum welche kann ist eine ich nach bitte mir über warum wer man this what the for from and that with are how can you which".split(separator: " ").map(String.init))
        var seen = Set<String>()
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count >= 3 && $0.count <= 48 && !ignored.contains($0) && seen.insert($0).inserted }
    }

    static func plan(_ raw: String) throws -> [String] {
        let initial = try FoldSearch.parts(raw, mode: .deep)
        var queries = initial
        let topics = initial.filter { FoldSearch.address($0) == nil }
        guard !topics.isEmpty else { return initial }
        for topic in topics {
            guard queries.count < 5 else { break }
            let subject = String(topic.prefix(242))
            let q = subject + " official documentation Primärquelle"
            _ = try FoldSearch.requestURL(q)
            queries.append(q)
        }
        if queries.count < 5, let topic = topics.first {
            let q = String(topic.prefix(242)) + " Studie Vergleich Grenzen Kritik"
            _ = try FoldSearch.requestURL(q)
            queries.append(q)
        }
        return queries
    }

    // Only the choice of a gap depends on the public result set. Page text
    // cannot submit arbitrary new terms or ask the app to fetch more links.
    static func followUp(_ raw: String, hits: [SearchHit]) throws -> String? {
        let base = try FoldSearch.parts(raw, mode: .deep)
        guard base.count < 6 else { return nil }
        let topics = base.filter { FoldSearch.address($0) == nil }
        guard let topic = topics.first else { return nil }
        let context = hits.prefix(18).map { ($0.title + " " + $0.snippet).lowercased() }.joined(separator: " ")
        let missing = terms(topics.joined(separator: " ")).filter { !context.contains($0) }
        let suffix = missing.isEmpty ? " unabhängige Untersuchung Daten aktuell" : " " + missing.prefix(3).joined(separator: " ") + " evidence"
        let q = String((String(topic.prefix(220)) + suffix).prefix(300))
        _ = try FoldSearch.requestURL(q)
        return q
    }

    static func excerpt(_ text: String, topic: String, limit: Int = 1400) -> String {
        guard limit > 0 else { return "" }
        if text.count <= limit { return text }
        let words = terms(topic)
        var sections = [(Int, Int, String)]()
        var rest = text[...]
        while !rest.isEmpty, sections.count < 140 {
            var next = rest.prefix(min(520, limit))
            if next.endIndex < rest.endIndex, let sep = next.suffix(110).lastIndex(where: { $0.isWhitespace }) {
                next = rest[...sep]
            }
            rest = rest[next.endIndex...]
            let body = String(next), lower = body.lowercased()
            let score = words.reduce(0) { $0 + (lower.contains($1) ? 5 : 0) }
            sections.append((sections.count, score, body))
        }
        sections.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        var selected = [(Int, String)](), left = limit
        for part in sections {
            let cost = part.2.count + (selected.isEmpty ? 0 : 3)
            guard cost <= left else { continue }
            selected.append((part.0, part.2))
            left -= cost
            if left < 80 { break }
        }
        return selected.sorted { $0.0 < $1.0 }.map { $0.1 }.joined(separator: " … ")
    }

    static func pdfExcerpt(_ text: String, topic: String, limit: Int = 1400) -> String {
        guard limit >= 32 else { return String(text.prefix(max(0, limit))) }
        let words = terms(topic)
        var pages = [(Int, Int, String, String)]()
        for (i, line) in text.split(separator: "\n").enumerated() {
            guard line.hasPrefix("[PDF S. "), let end = line.firstIndex(of: "]") else { continue }
            let label = String(line[...end]) + " "
            let body = String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = body.lowercased()
            let score = words.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            if !body.isEmpty { pages.append((i, score, label, body)) }
        }
        pages.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        let selected = pages.prefix(min(3, max(1, limit / 160)))
        let per = limit / max(1, selected.count)
        let result = selected.map { $0.2 + excerpt($0.3, topic: topic, limit: per - $0.2.count - 4) }.joined(separator: "\n")
        return result.isEmpty ? String(text.prefix(limit)) : result
    }

    static func published(_ html: String) -> String? {
        let start = String(html.prefix(120_000))
        let pattern = #"(?i)(?:article:published_time|datePublished|publishdate|date_published)[^<>]{0,80}?((?:19|20)\d{2}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01]))"#
        guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: start, range: NSRange(start.startIndex..., in: start)),
              let range = Range(match.range(at: 1), in: start) else { return nil }
        return String(start[range])
    }

    static func diversified(_ hits: [SearchHit], limit: Int = 8) -> [SearchHit] {
        var seen = Set<String>(), unique = [SearchHit](), others = [SearchHit]()
        for hit in hits {
            let domain = (hit.url.host ?? "").lowercased().replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
            if seen.insert(domain).inserted { unique.append(hit) } else { others.append(hit) }
        }
        return Array((unique + others).prefix(limit))
    }

    typealias Update = @Sendable (String) async -> Void
    static func execute(_ raw: String, update: Update?) async throws -> [SearchHit] {
        let queries = try plan(raw)
        await update?("1/4 · \(queries.count) Suchaufträge und Direktlinks prüfen")
        let first = try await FoldSearch.run(queries, mode: .deep)
        var combined = FoldSearch.combine(first.map(\.hits))
        var queriesRun = queries.count
        await update?("2/4 · \(combined.count) Treffer, Gegenbelege und Lücken prüfen")
        if queries.count < 6, let next = try followUp(raw, hits: combined), !queries.contains(next) {
            queriesRun += 1
            let second = try await FoldSearch.run([next], mode: .deep)
            combined = FoldSearch.combine([combined] + second.map(\.hits))
        }
        guard !combined.isEmpty else { throw first.compactMap(\.failure).first ?? WebIssue.empty }
        let direct = queries.filter { FoldSearch.address($0) != nil }.count
        let candidates = diversified(combined.filter { !$0.pageRead }, limit: 8 - direct)
        await update?("3/4 · Lese \(direct + candidates.count) Seiten aus \(queriesRun) Aufträgen")
        let loaded = try await FoldSearch.run(candidates.map { $0.url.absoluteString }, mode: .deep)
        var pages = [URL: SearchHit]()
        for batch in loaded {
            let item = candidates[batch.index]
            if let source = batch.hits.first, source.pageRead, source.url == item.url {
                pages[item.url] = SearchHit(title: item.title, url: item.url, snippet: source.snippet, pageRead: true, published: source.published, pdf: source.pdf)
            }
        }
        let directHits = combined.filter(\.pageRead)
        let selected = candidates.map { pages[$0.url] ?? $0 }
        let result = directHits + selected.filter(\.pageRead) + selected.filter { !$0.pageRead }
        try Task.checkCancellation()
        await update?("4/4 · \(result.filter(\.pageRead).count) gelesene Seiten und \(result.filter { !$0.pageRead }.count) Suchauszüge auswerten")
        return result.map { hit in
            let body = hit.pdf == true ? pdfExcerpt(hit.snippet, topic: raw) : excerpt(hit.snippet, topic: raw)
            return SearchHit(title: hit.title, url: hit.url, snippet: body, pageRead: hit.pageRead, published: hit.published, pdf: hit.pdf)
        }
    }

    static func references(_ response: String, web: Int, notes: Int) -> String {
        // This is a structural check only. It never certifies factual support.
        let raw = String(response.prefix(160_000))
        guard let pattern = try? NSRegularExpression(pattern: #"\[(N?)(\d{1,5})\](?!\()"#) else { return "" }
        var used = Set<Int>(), local = Set<Int>(), unknown = Set<String>()
        for match in pattern.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)).prefix(1_000) {
            guard let full = Range(match.range, in: raw), let number = Range(match.range(at: 2), in: raw),
                  let index = Int(raw[number]) else { continue }
            let vault = match.range(at: 1).length > 0
            if index < 1 || index > (vault ? notes : web) {
                if unknown.count < 16 { unknown.insert(String(raw[full])) }
            } else if vault { local.insert(index) } else { used.insert(index) }
        }
        var summary = "Genannte Quellen · \(used.count) von \(web) im Web"
        if notes > 0 { summary += " · \(local.count) von \(notes) im Vault" }
        if !unknown.isEmpty { summary += "\nOhne Treffer in der Liste · " + unknown.sorted().joined(separator: ", ") }
        if used.isEmpty { summary += "\nKeine passenden Nummern im Format [1] gefunden." }
        return summary + "\nGeprüft sind die Verweisnummern. Vergleiche die Aussage mit dem Auszug."
    }

    static let instructions = """
    Research brief: Write a concise, structured report in the user's language. Start with the answer.
    Compare the sources by claim, reliability and recency. Distinguish excerpts from downloaded pages.
    Cite every factual paragraph with supporting source numbers [1], [2], etc. For any separately provided
    local notes use [N1] and clearly distinguish them from public findings. Do not invent dates, sources
    or agreement. Identify opposing claims and gaps explicitly. If fewer than two independent sources
    support a claim, say so. Finish with open questions and a practical next step. Do not print URLs.
    """
}
