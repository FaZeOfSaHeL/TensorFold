import Foundation
import UIKit
import JavaScriptCore
import EventKit

struct ParsedToolCall: Identifiable {
    let id = UUID()
    let name: String
    let arguments: [String: String]
}

enum ToolRuntime {
    static func systemPrompt(basePrompt: String, toolsEnabled: Bool, allowWebFetch: Bool) -> String {
        guard toolsEnabled else { return basePrompt }
        var lines: [String] = [
            "run_javascript(code): Run JS offline for math/date/JSON/code.",
            "get_device_info(): Local date, time, timezone, device, battery.",
            "read_clipboard() / write_clipboard(text): iOS clipboard.",
            "notes_list() / notes_read(name) / notes_write(name, content): Local notes.",
            "calendar_events(days_ahead): Upcoming Calendar events.",
            "create_reminder(title, notes): Add iOS Reminder.",
            "run_shortcut(name, input): Run Apple Shortcut."
        ]
        if allowWebFetch {
            lines.append("web_fetch(url): Fetch public https:// page text.")
        }
        return """
        \(basePrompt)
        Tools:
        \(lines.joined(separator: "\n"))
        Call a tool only when needed using:
        <tool_call><function=NAME><parameter=KEY>VALUE</parameter></function></tool_call>
        """
    }

    static func parseToolCalls(from text: String) -> (calls: [ParsedToolCall], cleanedText: String) {
        var calls: [ParsedToolCall] = []
        var cleaned = text

        let pattern = #"<tool_call>\s*(.*?)\s*</tool_call>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return ([], text)
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for m in matches {
            let body = nsText.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let xmlCall = parseQwen4XmlCall(body) {
                calls.append(xmlCall)
            } else if let jsonCall = parseJsonCall(body) {
                calls.append(jsonCall)
            }
        }
        if !matches.isEmpty {
            cleaned = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: nsText.length), withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (calls, cleaned)
    }

    private static func parseQwen4XmlCall(_ body: String) -> ParsedToolCall? {
        let fnPattern = #"<function=([^>\s]+)>\s*(.*?)\s*</function>"#
        guard let fnRegex = try? NSRegularExpression(pattern: fnPattern, options: [.dotMatchesLineSeparators]),
              let fnMatch = fnRegex.firstMatch(in: body, range: NSRange(location: 0, length: (body as NSString).length)) else {
            return nil
        }
        let nsBody = body as NSString
        let fnName = nsBody.substring(with: fnMatch.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        let inner = nsBody.substring(with: fnMatch.range(at: 2))
        var args: [String: String] = [:]
        let pPattern = #"<parameter=([^>\s]+)>\s*(.*?)\s*</parameter>"#
        if let pRegex = try? NSRegularExpression(pattern: pPattern, options: [.dotMatchesLineSeparators]) {
            let nsInner = inner as NSString
            for pm in pRegex.matches(in: inner, range: NSRange(location: 0, length: nsInner.length)) {
                let k = nsInner.substring(with: pm.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let v = nsInner.substring(with: pm.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                args[k] = v
            }
        }
        return ParsedToolCall(name: fnName, arguments: args)
    }

    private static func parseJsonCall(_ body: String) -> ParsedToolCall? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["name"] as? String else {
            return nil
        }
        var args: [String: String] = [:]
        if let dict = obj["arguments"] as? [String: Any] {
            for (k, v) in dict {
                if let s = v as? String {
                    args[k] = s
                } else if let d = try? JSONSerialization.data(withJSONObject: v), let s = String(data: d, encoding: .utf8) {
                    args[k] = s
                } else {
                    args[k] = "\(v)"
                }
            }
        }
        return ParsedToolCall(name: name, arguments: args)
    }

    static func execute(_ call: ParsedToolCall, allowWebFetch: Bool, documentsURL: URL) async -> ToolExecutionRecord {
        let t0 = CFAbsoluteTimeGetCurrent()
        let argSummary = call.arguments.isEmpty
            ? "{}"
            : call.arguments.map { "\($0.key)=\($0.value.prefix(80))" }.sorted().joined(separator: ", ")

        let (output, isErr): (String, Bool)
        switch call.name {
        case "run_javascript":
            (output, isErr) = runJavaScript(call.arguments["code"] ?? "")
        case "get_device_info":
            (output, isErr) = await getDeviceInfo()
        case "read_clipboard":
            (output, isErr) = await MainActor.run {
                let text = UIPasteboard.general.string ?? "(clipboard is empty)"
                return (text, false)
            }
        case "write_clipboard":
            let text = call.arguments["text"] ?? ""
            (output, isErr) = await MainActor.run {
                UIPasteboard.general.string = text
                return ("Copied \(text.count) characters to clipboard.", false)
            }
        case "notes_list":
            (output, isErr) = listNotes(documentsURL: documentsURL)
        case "notes_read":
            (output, isErr) = readNote(name: call.arguments["name"] ?? "", documentsURL: documentsURL)
        case "notes_write":
            (output, isErr) = writeNote(name: call.arguments["name"] ?? "", content: call.arguments["content"] ?? "", documentsURL: documentsURL)
        case "calendar_events":
            let days = Int(call.arguments["days_ahead"] ?? "7") ?? 7
            (output, isErr) = await fetchCalendarEvents(daysAhead: min(30, max(1, days)))
        case "create_reminder":
            (output, isErr) = await createReminder(title: call.arguments["title"] ?? "", notes: call.arguments["notes"])
        case "run_shortcut":
            (output, isErr) = await runShortcut(name: call.arguments["name"] ?? "", input: call.arguments["input"])
        case "web_fetch":
            if !allowWebFetch {
                (output, isErr) = ("Error: web_fetch is disabled in Models settings.", true)
            } else {
                (output, isErr) = await fetchWebPage(urlStr: call.arguments["url"] ?? "")
            }
        default:
            (output, isErr) = ("Error: unknown tool '\(call.name)'.", true)
        }

        let dtMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        return ToolExecutionRecord(
            name: call.name,
            argumentsSummary: argSummary,
            output: output,
            durationMs: dtMs,
            isError: isErr
        )
    }

    private static func runJavaScript(_ code: String) -> (String, Bool) {
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ("Error: empty JavaScript code.", true)
        }
        guard let ctx = JSContext() else {
            return ("Error: failed to initialize JavaScriptCore.", true)
        }
        var logs: [String] = []
        var jsError: String?
        ctx.exceptionHandler = { _, exc in
            jsError = exc?.toString() ?? "JavaScript exception"
        }
        let logBlock: @convention(block) (String) -> Void = { msg in
            logs.append(msg)
        }
        ctx.setObject(logBlock, forKeyedSubscript: "__tf_log" as NSString)
        ctx.evaluateScript("var console = { log: function() { __tf_log(Array.prototype.slice.call(arguments).map(function(x){ return typeof x === 'object' ? JSON.stringify(x) : String(x); }).join(' ')); } };")
        let result = ctx.evaluateScript(code)
        if let err = jsError {
            return ("JS Error: \(err)", true)
        }
        var parts: [String] = []
        if !logs.isEmpty {
            parts.append(logs.joined(separator: "\n"))
        }
        if let res = result, !res.isUndefined {
            parts.append(res.toString() ?? "")
        }
        let out = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (out.isEmpty ? "(undefined)" : String(out.prefix(3500)), false)
    }

    private static func getDeviceInfo() async -> (String, Bool) {
        await MainActor.run {
            let dev = UIDevice.current
            dev.isBatteryMonitoringEnabled = true
            let batteryPct = dev.batteryLevel >= 0 ? "\(Int(round(dev.batteryLevel * 100)))%" : "unknown"
            let batteryState: String
            switch dev.batteryState {
            case .charging: batteryState = "charging"
            case .full: batteryState = "full"
            case .unplugged: batteryState = "unplugged"
            default: batteryState = "unknown"
            }
            let thermal: String
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: thermal = "nominal"
            case .fair: thermal = "fair"
            case .serious: thermal = "serious"
            case .critical: thermal = "critical"
            @unknown default: thermal = "unknown"
            }
            let fmt = DateFormatter()
            fmt.dateStyle = .full
            fmt.timeStyle = .long
            fmt.timeZone = TimeZone.current
            let info: [String: Any] = [
                "local_datetime": fmt.string(from: Date()),
                "iso8601_utc": ISO8601DateFormatter().string(from: Date()),
                "timezone": TimeZone.current.identifier,
                "device_model": dev.model,
                "system": "\(dev.systemName) \(dev.systemVersion)",
                "battery": "\(batteryPct) (\(batteryState))",
                "thermal_state": thermal,
                "physical_memory_gib": round(Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0) * 100.0) / 100.0
            ]
            if let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                return (str, false)
            }
            return ("Device: \(dev.model) \(dev.systemName) \(dev.systemVersion)", false)
        }
    }

    private static func notesDir(_ documentsURL: URL) -> URL {
        let dir = documentsURL.appendingPathComponent("AgentNotes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func sanitizeNoteName(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? "note.txt" : base
    }

    private static func listNotes(documentsURL: URL) -> (String, Bool) {
        let dir = notesDir(documentsURL)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()) ?? []
        return (files.isEmpty ? "(no notes saved yet)" : files.joined(separator: "\n"), false)
    }

    private static func readNote(name: String, documentsURL: URL) -> (String, Bool) {
        let target = notesDir(documentsURL).appendingPathComponent(sanitizeNoteName(name))
        guard let text = try? String(contentsOf: target, encoding: .utf8) else {
            return ("Error: note '\(sanitizeNoteName(name))' not found.", true)
        }
        return (String(text.prefix(3500)), false)
    }

    private static func writeNote(name: String, content: String, documentsURL: URL) -> (String, Bool) {
        let clean = sanitizeNoteName(name)
        let target = notesDir(documentsURL).appendingPathComponent(clean)
        do {
            try content.write(to: target, atomically: true, encoding: .utf8)
            return ("Saved note '\(clean)' (\(content.count) chars).", false)
        } catch {
            return ("Error saving note: \(error.localizedDescription)", true)
        }
    }

    private static func fetchCalendarEvents(daysAhead: Int) async -> (String, Bool) {
        let store = EKEventStore()
        do {
            let granted = try await store.requestFullAccessToEvents()
            guard granted else {
                return ("Calendar access denied by user.", true)
            }
            let now = Date()
            let end = Calendar.current.date(byAdding: .day, value: daysAhead, to: now) ?? now.addingTimeInterval(Double(daysAhead) * 86400)
            let pred = store.predicateForEvents(withStart: now, end: end, calendars: nil)
            let events = store.events(matching: pred).sorted { $0.startDate < $1.startDate }.prefix(20)
            if events.isEmpty {
                return ("No upcoming events in the next \(daysAhead) days.", false)
            }
            let fmt = DateFormatter()
            fmt.dateStyle = .medium
            fmt.timeStyle = .short
            let lines = events.map { ev -> String in
                let loc = (ev.location?.isEmpty == false) ? " @ \(ev.location!)" : ""
                return "- \(fmt.string(from: ev.startDate)): \(ev.title ?? "(untitled)")\(loc)"
            }
            return (lines.joined(separator: "\n"), false)
        } catch {
            return ("Calendar error: \(error.localizedDescription)", true)
        }
    }

    private static func createReminder(title: String, notes: String?) async -> (String, Bool) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return ("Error: reminder title is empty.", true) }
        let store = EKEventStore()
        do {
            let granted = try await store.requestFullAccessToReminders()
            guard granted else {
                return ("Reminders access denied by user.", true)
            }
            let rem = EKReminder(eventStore: store)
            rem.title = cleanTitle
            rem.notes = notes
            rem.calendar = store.defaultCalendarForNewReminders()
            try store.save(rem, commit: true)
            return ("Created reminder: '\(cleanTitle)'.", false)
        } catch {
            return ("Reminder error: \(error.localizedDescription)", true)
        }
    }

    private static func runShortcut(name: String, input: String?) async -> (String, Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("Error: shortcut name is empty.", true) }
        var comps = URLComponents()
        comps.scheme = "shortcuts"
        comps.host = "run-shortcut"
        var items = [URLQueryItem(name: "name", value: trimmed)]
        if let inp = input, !inp.isEmpty {
            items.append(URLQueryItem(name: "input", value: "text"))
            items.append(URLQueryItem(name: "text", value: inp))
        }
        comps.queryItems = items
        guard let url = comps.url else { return ("Error: invalid shortcut URL.", true) }
        return await MainActor.run {
            UIApplication.shared.open(url)
            return ("Launched Apple Shortcut '\(trimmed)'.", false)
        }
    }

    private static func fetchWebPage(urlStr: String) async -> (String, Bool) {
        guard let link = FoldSearch.address(urlStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return ("Öffentliche HTTPS-Adresse ohne Zugangsdaten erforderlich.", true)
        }
        do {
            let hits = try await FoldSearch.lookup(link.absoluteString, mode: .full)
            guard let page = hits.first, page.url == link, page.pageRead else { throw WebIssue.link }
            return (String(page.snippet.prefix(3500)), false)
        } catch { return ("Die öffentliche Seite ist nicht als Text erreichbar.", true) }
    }
}

// MARK: Online lookup
import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
#if canImport(Darwin)
import Darwin
#endif

enum SearchMode: String, CaseIterable {
    case offline = "Offline", auto = "Auto", web = "Web", full = "Vollzugriff", deep = "Deep Research"

    func wants(_ text: String) -> Bool {
        guard self != .offline else { return false }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return false }
        let value = input.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "de_DE"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        func matches(_ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }

        if matches(#"^/web\s+\S"#) { return true }
        if matches(#"\b(?:obsidian|vaults?|uber mich|wer bin ich|about me|who am i|(?:mein\w*|unser\w*|den|die|aus|in) (?:wiki|notizen|wissensdatenbank|notizbuch|profil|projekte?)|notiz(?:en)? (?:zum|uber|zu)|my notes)\b"#) {
            return false
        }
        if value.hasPrefix("/") || value.contains("```") ||
            matches(#"\b(?:ohne (?:web\w*|internet\w*|online\w*|suche)|nicht (?:online|im (?:web|internet)|suchen|recherchieren)|kein(?:e|en)? (?:websuche|internetzugriff)|bleib offline|offline bleiben|no web|(?:do not|don['’]t) (?:browse|search|open))\b"#) {
            return false
        }
        if matches(#"^(?:(?:bitte|mal|kannst du|konntest du|wurdest du)\s+)*(?:recherchier(?:e|en)?|google|websuche|such(?:e)?(?: mal)? (?:im (?:web|netz|internet)|online|nach)|(?:schau|pruf|guck|sieh|check)(?:e)?(?: mal)? (?:online|im (?:web|netz|internet))|search (?:online|the (?:web|internet)|for)|look up|browse the web)\b"#) ||
            matches(#"^(?:bitte )?such(?:e)?\s+\S"#) ||
            matches(#"\b(?:such(?:e)?|schau(?:e)?|pruf(?:e)?|finde|recherchier(?:e)?)\b.{0,50}\b(?:online|im web|im internet|auf google)\b"#) {
            return true
        }
        if matches(#"\b(?:mein name ist|meine (?:dateien|nachrichten|notizen|passworter|termine|erinnerungen)|was haben wir)\b"#) ||
            Self.isCapabilityQuestion(input) ||
            matches(#"^(?:hallo|hey|hi|moin|servus|danke|vielen dank|guten (?:morgen|tag|abend)|hello|thanks|ok|ja|nein|weiter|mach weiter|kannst du das)[.!? ]*$"#) { return false }
        if self == .web || self == .full || self == .deep { return true }
        return matches(#"\b(aktuell\w*|heute|derzeit|momentan|jetzt|neueste\w*|neuste\w*|gestern|morgen|nachrichten|wetter\w*|offnungszeiten|geoffnet|preis\w*|such[e]?|recherchier[e]?|internet|online|quellen|googl[e]?|news|latest|search|current\w*|today|weather|https?)\b"#)
    }
    static func isCapabilityQuestion(_ text: String) -> Bool {
        let value = text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "de_DE"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        func matches(_ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }
        // A selected web mode does not turn a question about this assistant into a public query.
        return matches(#"\b(?:wer (?:bist|warst) du|wie (?:hei(?:ß|ss)t|funktionierst|arbeitest|denkst|geht(?:'s|s)?(?: es)? dir)|was (?:bist du|machst du|kannst du|wei(?:ß|ss)t du uber mich|ist dein name|sind deine (?:funktionen|fahigkeiten|moglichkeiten))|(?:welche|was fur)\s+(?:\w+\s+){0,3}(?:funktionen|fahigkeiten|tools|werkzeuge|moglichkeiten|zugriffe|modell)\s+(?:hast|bietest|bist|nutzt|verwendest|kannst) du|was hast du fur (?:funktionen|fahigkeiten|tools|werkzeuge|moglichkeiten|zugriffe|ein modell)|hast du (?:\w+ ){0,3}(?:zugriff|internet|webzugang)|kannst du (?:\w+ ){0,4}(?:ins internet|im internet|im web|online|auf meine|mir helfen|dich erinnern)|erinnerst du dich|stell dich vor|erzahl mir (?:etwas )?uber dich|what (?:can you do|are your capabilities|is your name|do you know about me)|who are you|how do you work|do you have (?:internet|web) access|tell me about yourself)\b"#)
    }
}

struct SearchHit: Codable, Sendable {
    let title: String
    let url: URL
    let snippet: String
    let pageRead: Bool
    let published: String?
    let pdf: Bool?
    init(title: String, url: URL, snippet: String, pageRead: Bool = false, published: String? = nil, pdf: Bool? = nil) {
        self.pdf = pdf
        self.published = published
        self.title = title
        self.url = url
        self.snippet = snippet
        self.pageRead = pageRead
    }
}

enum WebIssue: String, Error, LocalizedError {
    case empty = "Keine passenden Treffer. Versuche andere Suchbegriffe."
    case service = "Die Suchmaschine antwortet nicht wie erwartet. Versuche es später erneut."
    case query = "Verwende pro Suchbegriff höchstens 300 Zeichen ohne Links oder Zugangsdaten. Trenne öffentliche HTTPS-Adressen und Suchbegriffe mit ||."
    case link = "Dieser Link kann nicht gelesen werden. Nutze eine direkte öffentliche HTTPS-Textseite ohne Anmeldedaten."
    case offline = "Verbindung fehlgeschlagen. Prüfe dein Internet oder wähle Offline."
    var errorDescription: String? { rawValue }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                          ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

enum FoldSearch {
    private static let privateSuffixes = Set(["local", "localhost", "internal", "lan", "home", "corp", "intranet",
                                               "onion", "arpa", "invalid", "test", "example", "localdomain", "private"])
    private static let sensitive = #"(?i)@|(?:gh[pousr]|github_pat|sk)[_-][a-z0-9_-]{10,}|-----BEGIN [\w ]*PRIVATE KEY|\bbearer\s+\S+|(?:^|[\s?&#;/])(?:password|passwort|passwd|(?:api|private|access)[_ -]?key|token|secret|authorization|signature|session(?:id)?|auth|otp|jwt|sig)\s*[:=]"#

    private static func decoded(_ value: String) -> String {
        var result = value
        for _ in 0..<2 {
            guard let next = result.removingPercentEncoding, next != result else { break }
            result = next
        }
        return result
    }

    static func address(_ raw: String) -> URL? {
        guard raw.utf8.count <= 2048, !raw.contains(where: { $0.isWhitespace }), !raw.contains("\\"),
              raw.rangeOfCharacter(from: .controlCharacters) == nil,
              var c = URLComponents(string: raw), c.scheme?.lowercased() == "https",
              c.user == nil, c.password == nil, c.port == nil || c.port == 443,
              let host = c.host?.lowercased(), host.utf8.count <= 253, host.contains("."),
              host.range(of: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"#, options: .regularExpression) != nil,
              let tld = host.split(separator: ".").last, !privateSuffixes.contains(String(tld)),
              !host.hasSuffix(".localhost.direct"), !host.hasSuffix(".nip.io"), !host.hasSuffix(".sslip.io"),
              !host.hasSuffix(".localtest.me"), !host.hasSuffix(".lvh.me") else { return nil }
        let plain = decoded(raw)
        guard plain.range(of: sensitive, options: .regularExpression) == nil,
              plain.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if let items = c.queryItems {
            var cleanItems: [URLQueryItem] = []
            for item in items {
                let key = decoded(item.name).lowercased().filter { $0.isLetter || $0.isNumber }
                guard !key.hasPrefix("xamz"), !key.hasPrefix("xgoog"),
                      !["token","secret","password","passwort","credential","signature","apikey","sessionid"].contains(where: { key.contains($0) }),
                      !["key","sig","auth","authorization","jwt","otp","session","code","passwd","ticket","sid",
                        "accesskey","oauth","clientid","privatekey","email","state"].contains(key) else { return nil }
                if !key.hasPrefix("utm") && !["gclid","fbclid","msclkid"].contains(key) { cleanItems.append(item) }
            }
            if cleanItems.count != items.count { c.queryItems = cleanItems.isEmpty ? nil : cleanItems }
        }
        c.scheme = "https"
        c.host = host
        c.fragment = nil
        c.port = nil
        if c.path.isEmpty { c.path = "/" }
        return c.url
    }

    static func clean(_ s: String, _ limit: Int) -> String {
        let source = String(s.prefix(limit * 8))
        return source.replacingOccurrences(of: #"(?is)<!--.*?(?:-->|\z)|<(script|style|noscript|template|svg)\b[^>]*>.*?(?:</\1\s*>|\z)|<[^>]*>"#,
                                           with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
            .replacingOccurrences(of: #"[\p{Cf}\p{Cc}]"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator:" ").prefix(limit).description
    }

    static func requestURL(_ q: String) throws -> URL {
        let plain = decoded(q)
        guard !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, q.count <= 300, q.utf8.count <= 1200,
              plain.rangeOfCharacter(from: .controlCharacters) == nil,
              plain.range(of: sensitive, options: .regularExpression) == nil,
              plain.range(of: #"(?i)://|www\.|password|passwort|api[_ -]?key|bearer |(?:^|\s)[a-z]:[\\/]|(?:^|\s)/(?:users|private|home|var)/"#,
                          options:.regularExpression) == nil else { throw WebIssue.query }
        var c = URLComponents(string: "https://freeserp.ai/api.php")!
        c.queryItems = [URLQueryItem(name:"index", value:"web"),URLQueryItem(name:"q",value:q),URLQueryItem(name:"size",value:"10")]
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = c.url else { throw WebIssue.query }
        return url
    }

    static func parse(_ data: Data, limit: Int = 5) throws -> [SearchHit] {
        guard let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let rows = obj["results"] as? [[String:Any]] else { throw WebIssue.service }
        var hits = [SearchHit]()
        var seen = Set<String>()
        for row in rows {
            guard let raw = row["url"] as? String, let url = address(raw),
                  let host = url.host, let body = row["snippet"] as? String else { continue }
            let snippet = clean(body, 380)
            guard !snippet.isEmpty, seen.insert(host.lowercased()).inserted else { continue }
            let name = clean(row["title"] as? String ?? "", 100)
            hits.append(SearchHit(title:name.isEmpty ? host : name, url:url, snippet:snippet))
            if hits.count == limit { break }
        }
        guard !hits.isEmpty else { throw WebIssue.empty }
        return hits
    }

    static func parts(_ raw: String, mode: SearchMode = .web) throws -> [String] {
        guard mode != .offline, raw.utf8.count <= 13000 else { throw WebIssue.query }
        let chunks = raw.components(separatedBy: "||").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard chunks.count <= (mode == .full || mode == .deep ? 6 : 3) else { throw WebIssue.query }
        var seen = Set<String>()
        var queries = [String]()
        for query in chunks {
            if let url = address(query) {
                if seen.insert(url.absoluteString).inserted { queries.append(url.absoluteString) }
            } else {
                _ = try requestURL(query)
                if seen.insert(query.lowercased()).inserted { queries.append(query) }
            }
        }
        return queries
    }

    // Interleave independent searches, keeping the first result for each canonical URL.
    static func combine(_ batches: [[SearchHit]]) -> [SearchHit] {
        var seen = Set<URL>()
        var hits = [SearchHit]()
        let longest = batches.map(\.count).max() ?? 0
        for i in 0..<longest {
            for batch in batches where i < batch.count {
                if seen.insert(batch[i].url).inserted { hits.append(batch[i]) }
            }
        }
        // Direct links were explicitly supplied and their text has already been loaded.
        return hits.filter { $0.pageRead } + hits.filter { !$0.pageRead }
    }

    static func pageCandidates(_ hits: [SearchHit], directCount: Int) -> [SearchHit] {
        var seen = Set<String>()
        let candidates = hits.filter { hit in
            guard !hit.pageRead, let host = hit.url.host else { return false }
            return seen.insert(host).inserted
        }
        return Array(candidates.prefix(max(0, 6 - directCount)))
    }

    struct Batch: Sendable {
        let index: Int
        let hits: [SearchHit]
        let failure: WebIssue?
    }

    static func run(_ requests: [String], mode: SearchMode) async throws -> [Batch] {
        var batches = [Batch]()
        // At most three active requests, including DNS checks. One bad page is not fatal.
        for start in stride(from: 0, to: requests.count, by: 3) {
            try Task.checkCancellation()
            let groupResult = await withTaskGroup(of: Batch.self, returning: [Batch].self) { group in
                for index in start..<min(requests.count, start + 3) {
                    let request = requests[index]
                    group.addTask {
                        do {
                            let hits = try await lookup(request, mode: mode)
                            return Batch(index: index, hits: hits, failure: nil)
                        } catch {
                            return Batch(index: index, hits: [], failure: (error as? WebIssue) ?? .offline)
                        }
                    }
                }
                var values = [Batch]()
                for await result in group { values.append(result) }
                return values
            }
            try Task.checkCancellation()
            batches.append(contentsOf: groupResult.sorted { $0.index < $1.index })
        }
        return batches
    }

    static func research(_ raw: String, mode: SearchMode = .web, update: DeepResearch.Update? = nil) async throws -> [SearchHit] {
        if mode == .deep { return try await DeepResearch.execute(raw, update: update) }
        try Task.checkCancellation()
        let queries = try parts(raw, mode: mode)
        let batches = try await run(queries, mode: mode)
        let hits = combine(batches.map(\.hits))
        guard !hits.isEmpty else { throw batches.compactMap(\.failure).first ?? WebIssue.empty }
        guard mode == .full else { return hits }
        // Direct links (including failed attempts) count towards the six-page limit.
        let attempted = queries.filter { address($0) != nil }.count
        let candidates = pageCandidates(hits, directCount: attempted)
        let pages = try await run(candidates.map { $0.url.absoluteString }, mode: mode)
        var read = [URL: SearchHit]()
        for page in pages {
            let item = candidates[page.index]
            if let source = page.hits.first, source.pageRead, source.url == item.url {
                read[item.url] = SearchHit(title: item.title, url: item.url, snippet: source.snippet, pageRead: true, published: source.published, pdf: source.pdf)
            }
        }
        try Task.checkCancellation()
        let enriched = hits.map { read[$0.url] ?? $0 }
        return Array((enriched.filter { $0.pageRead } + enriched.filter { !$0.pageRead }).prefix(6))
    }

    // Reject local and non-routable destinations, including mixed DNS answers.
    static func globallyRoutable(_ bytes: [UInt8]) -> Bool {
        if bytes.count == 4 {
            let a = bytes[0], b = bytes[1], c = bytes[2]
            if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
            if a == 100 && (64...127).contains(b) { return false }
            if a == 169 && b == 254 || a == 172 && (16...31).contains(b) { return false }
            if a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99)) { return false }
            if a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)) { return false }
            if a == 203 && b == 0 && c == 113 { return false }
            return true
        }
        guard bytes.count == 16 else { return false }
        if bytes.starts(with: [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]) {
            return globallyRoutable(Array(bytes.suffix(4)))
        }
        guard (0x20...0x3f).contains(bytes[0]) else { return false }
        if bytes.starts(with: [0x20,0x02]) || bytes.starts(with: [0x20,0x01,0x0d,0xb8]) { return false }
        if bytes.starts(with: [0x20,0x01]) && bytes[2] <= 1 { return false }
        return true
    }

    #if canImport(Darwin)
    private static func publicDNS(_ host: String) throws {
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, nil, &first) == 0, let head = first else { throw WebIssue.offline }
        defer { freeaddrinfo(head) }
        var node = first
        var valid = false
        while let record = node {
            let item = record.pointee
            node = item.ai_next
            guard let addr = item.ai_addr else { continue }
            let bytes: [UInt8]
            if item.ai_family == AF_INET {
                let v4 = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                bytes = withUnsafeBytes(of: v4) { Array($0) }
            } else if item.ai_family == AF_INET6 {
                let v6 = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                bytes = withUnsafeBytes(of: v6) { Array($0) }
            } else { continue }
            guard globallyRoutable(bytes) else { throw WebIssue.link }
            valid = true
        }
        if !valid { throw WebIssue.offline }
    }
    #endif

    static func pdfText(_ bytes: Data) throws -> String {
        #if canImport(PDFKit)
        guard bytes.count <= 4_194_304, bytes.starts(with: Data("%PDF-".utf8)),
              let document = PDFDocument(data: bytes), !document.isLocked,
              document.allowsCopying, document.pageCount > 0 else { throw WebIssue.link }
        var result = ""
        for n in 0..<min(80, document.pageCount) {
            try Task.checkCancellation()
            if result.count >= 52_000 { break }
            let page: String = autoreleasepool {
                guard let text = document.page(at: n)?.string else { return "" }
                return text.prefix(52_000).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            }
            if !page.isEmpty { result += "[PDF S. \(n + 1)] " + page + "\n" }
        }
        guard !result.isEmpty else { throw WebIssue.link }
        return String(result.prefix(52_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        #else
        throw WebIssue.link
        #endif
    }

    static func lookup(_ q: String, mode: SearchMode = .web) async throws -> [SearchHit] {
        try Task.checkCancellation()
        guard mode != .offline else { throw WebIssue.offline }
        let direct = address(q)
        let url = try direct ?? requestURL(q)
        guard let host = url.host else { throw WebIssue.link }
        #if canImport(Darwin)
        try await Task.detached(priority: .utility) { try publicDNS(host) }.value
        try Task.checkCancellation()
        #else
        throw WebIssue.offline
        #endif
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForResource = 18
        cfg.timeoutIntervalForRequest = 12
        let session = URLSession(configuration:cfg, delegate:NoRedirect(), delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url:url)
        req.setValue(direct == nil ? "application/json" : "text/html, text/plain, application/pdf", forHTTPHeaderField:"Accept")
        let (bytes, response) = try await session.bytes(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw direct == nil ? WebIssue.service : WebIssue.link }
        let isPDF = direct != nil && response.mimeType == "application/pdf"
        if direct != nil && !isPDF && !["text/html","text/plain"].contains(response.mimeType ?? "") { throw WebIssue.link }
        let limit = isPDF ? 4_194_304 : 512 * 1024
        if isPDF && response.expectedContentLength > Int64(limit) { throw WebIssue.link }
        var data = Data()
        for try await b in bytes {
            if data.count >= limit {
                if isPDF { throw WebIssue.link }
                break
            }
            data.append(b)
        }
        try Task.checkCancellation()
        if isPDF {
            let text = try pdfText(data)
            return [SearchHit(title: "PDF · " + host, url: url, snippet: text, pageRead: true, pdf: true)]
        }
        if direct != nil {
            var html = String(decoding:data,as:UTF8.self)
            let published = DeepResearch.published(html)
            var pageTitle = host
            if let range = html.range(of: #"(?is)<title[^>]*>.{1,2048}?</title>"#, options: .regularExpression) {
                let name = clean(String(html[range]), 140)
                if !name.isEmpty { pageTitle = name }
            }
            if let body = html.range(of: #"(?i)<body\b[^>]*>"#, options: .regularExpression) {
                html = String(html[body.upperBound...])
            }
            let excerpt = clean(html, mode == .deep ? 52_000 : 3000)
            guard !excerpt.isEmpty else { throw WebIssue.link }
            return [SearchHit(title: pageTitle, url: url, snippet: excerpt, pageRead: true, published: published)]
        }
        return try parse(data, limit: mode == .deep ? 8 : (mode == .full ? 6 : 5))
    }
}
