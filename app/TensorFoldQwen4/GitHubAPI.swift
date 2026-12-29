import Foundation

enum GitHubIssue: LocalizedError, Equatable {
    case invalid(String)
    case http(Int)
    case stale
    case unavailable
    case malformed
    case readonly

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .stale: return "Der Stand auf GitHub hat sich geändert. Sichere deinen Entwurf und lade den Branch neu."
        case .readonly: return "Änderungen sind nur mit Token auf einem ungeschützten Arbeitsbranch möglich."
        case .unavailable: return "GitHub war nicht erreichbar. Prüfe bei einem Schreibversuch den Stand auf GitHub, bevor du es erneut versuchst."
        case .malformed: return "Unerwartete Antwort von GitHub. Prüfe vor einem erneuten Versuch den aktuellen Stand."
        case .http(401): return "Token ungültig oder abgelaufen. Hinterlege ein gültiges Token."
        case .http(403), .http(429): return "GitHub verweigert den Zugriff. Prüfe die Token-Rechte und das Anfragelimit."
        case .http(404): return "Nicht gefunden oder kein Zugriff. Prüfe Repository, Branch und Berechtigungen."
        case .http(409): return "Konflikt auf GitHub. Lade den Branch neu und prüfe deine Änderung."
        case .http(422): return "GitHub hat die Angaben abgelehnt. Prüfe Namen, Unterschiede und bereits vorhandene Einträge."
        case .http(let code): return "GitHub meldet HTTP \(code). Prüfe den aktuellen Stand auf GitHub."
        }
    }
}

struct GitHubRepository: Decodable, Equatable {
    let id: Int64
    let full_name: String
    let default_branch: String
    let isPrivate: Bool

    enum CodingKeys: String, CodingKey {
        case id, full_name, default_branch
        case isPrivate = "private"
    }

    var web: String { "https://github.com/" + full_name }
}

struct GitHubBranch: Decodable, Equatable {
    struct Commit: Decodable, Equatable { let sha: String }
    let name: String
    let commit: Commit
    let protected: Bool

    func editable(in repo: GitHubRepository) -> Bool {
        !protected && name.caseInsensitiveCompare(repo.default_branch) != .orderedSame
    }
}

struct GitHubEntry: Decodable {
    let type: String
    let path: String
    let name: String
    let sha: String
    let size: Int
    let submodule_git_url: String?
    let encoding: String?
    let content: String?

    var isDirectory: Bool { type == "dir" }
    var isTextCandidate: Bool {
        type == "file" && submodule_git_url == nil && (0...GitHubEdit.limit).contains(size)
    }

    func text() throws -> String {
        guard isTextCandidate, encoding == "base64", let content,
              let data = Data(base64Encoded: content.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")),
              data.count == size, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw GitHubIssue.invalid("Unterstützt werden UTF-8-Textdateien bis 120.000 Byte.")
        }
        return text
    }
}

struct GitHubRun: Decodable, Identifiable {
    let id: Int64
    let run_number: Int
    let name: String?
    let status: String
    let conclusion: String?
    let head_sha: String
    var state: String {
        switch conclusion ?? status {
        case "success": return "Erfolgreich"
        case "failure": return "Fehlgeschlagen"
        case "in_progress": return "Läuft"
        case "queued", "waiting", "pending", "requested": return "Wartet"
        case "cancelled": return "Abgebrochen"
        case "skipped": return "Übersprungen"
        case "timed_out": return "Zeitüberschreitung"
        default: return conclusion ?? status
        }
    }
}

// One contiguous replacement keeps the review linear even for large rewrites.
struct GitHubDifference {
    let firstLine: Int
    let removed: String
    let inserted: String
    let removals: Int
    let additions: Int

    init(old: String?, new: String) {
        func lines(_ text: String) -> [String] {
            if text.isEmpty { return [] }
            return text.utf8.split(separator: 10, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        }
        let before = lines(old ?? "")
        let after = lines(new)
        var prefix = 0
        while prefix < min(before.count, after.count) && before[prefix].utf8.elementsEqual(after[prefix].utf8) {
            prefix += 1
        }
        var a = before.count
        var b = after.count
        while a > prefix && b > prefix && before[a - 1].utf8.elementsEqual(after[b - 1].utf8) {
            a -= 1
            b -= 1
        }
        firstLine = prefix + 1
        removals = a - prefix
        additions = b - prefix
        removed = before[prefix..<a].map { "− " + $0.replacingOccurrences(of: "\r", with: "␍") }.joined(separator: "\n")
        inserted = after[prefix..<b].map { "+ " + $0.replacingOccurrences(of: "\r", with: "␍") }.joined(separator: "\n")
    }
}

struct GitHubEdit {
    static let limit = 120_000
    let path: String
    let sha: String?
    let original: String?
    let text: String
    let message: String

    func check() throws {
        guard GitHubAPI.validPath(path) else { throw GitHubIssue.invalid("Gib einen relativen Dateipfad ohne leere Abschnitte oder .. ein.") }
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message.count <= 200 else { throw GitHubIssue.invalid("Gib eine Commit-Nachricht mit 1 bis 200 Zeichen ein.") }
        guard !text.utf8.contains(0), text.utf8.count <= Self.limit else {
            throw GitHubIssue.invalid("Der Text darf höchstens 120.000 Byte groß sein und keine Nullzeichen enthalten.")
        }
        guard (sha == nil) == (original == nil) else { throw GitHubIssue.stale }
        if let original, original.utf8.elementsEqual(text.utf8) { throw GitHubIssue.invalid("Die Datei ist unverändert.") }
    }

    func body(branch: String) -> [String: String] {
        var result = ["message": message, "branch": branch, "content": Data(text.utf8).base64EncodedString()]
        result["sha"] = sha
        return result
    }
}

private final class GitHubNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct GitHubAPI {
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    private let token: String?
    private let transport: Transport
    private let root: [String]
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func repositoryName(_ input: String) throws -> String {
        var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "https://github.com/"
        if name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        if name.hasSuffix("/") { name.removeLast() }
        if name.hasSuffix(".git") { name.removeLast(4) }
        let components = name.components(separatedBy: "/")
        guard components.count == 2, components.allSatisfy({ part in
            !part.isEmpty && part.count <= 100 && part != "." && part != ".." &&
            part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }
        }) else { throw GitHubIssue.invalid("Verwende Eigentümer/Repository oder eine GitHub-Repository-URL.") }
        return name
    }

    static func validPath(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 1024, !value.contains("\\"),
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        return value.components(separatedBy: "/").allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.lowercased() != ".git" && $0.utf8.count <= 255
        }
    }

    static func validBranch(_ name: String) -> Bool {
        guard validPath(name), name != "@", !name.hasPrefix("-"), !name.hasPrefix("refs/"),
              !name.hasSuffix("."), !name.contains(".."), !name.contains("@{"),
              name.rangeOfCharacter(from: CharacterSet(charactersIn: " ~^:?*[")) == nil else { return false }
        return name.components(separatedBy: "/").allSatisfy { !$0.hasPrefix(".") && !$0.hasSuffix(".lock") }
    }

    init(repository: String, token: String?, transport: Transport? = nil) throws {
        root = ["repos"] + (try Self.repositoryName(repository)).components(separatedBy: "/")
        self.token = token
        self.transport = transport ?? Self.fetch
    }

    private static func fetch(_ request: URLRequest) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config, delegate: GitHubNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw GitHubIssue.malformed }
        return (data, status)
    }

    private func call<T: Decodable>(_ path: [String] = [], query: [URLQueryItem] = [],
                                    method: String = "GET", values: [String: String]? = nil) async throws -> T {
        try Task.checkCancellation()
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.percentEncodedPath = "/" + (root + path).map { $0.addingPercentEncoding(withAllowedCharacters: Self.allowed) ?? "" }.joined(separator: "/")
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw GitHubIssue.malformed }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("TensorFold-iOS", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let values {
            guard token != nil else { throw GitHubIssue.readonly }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(values)
        }
        let result: (Data, Int)
        do { result = try await transport(request) }
        catch { throw GitHubIssue.unavailable }
        guard (200...201).contains(result.1) else { throw GitHubIssue.http(result.1) }
        guard let response = try? JSONDecoder().decode(T.self, from: result.0) else { throw GitHubIssue.malformed }
        return response
    }

    func repository() async throws -> GitHubRepository {
        let result: GitHubRepository = try await call()
        guard result.full_name.lowercased() == root.dropFirst().joined(separator: "/").lowercased() else { throw GitHubIssue.stale }
        return result
    }

    func branches(page: Int = 1) async throws -> [GitHubBranch] {
        try await call(["branches"], query: [.init(name: "per_page", value: "100"), .init(name: "page", value: String(page))])
    }

    func branch(_ name: String) async throws -> GitHubBranch {
        guard Self.validBranch(name) else { throw GitHubIssue.invalid("Ungültiger Branch-Name.") }
        let result: GitHubBranch = try await call(["branches", name])
        guard result.name.utf8.elementsEqual(name.utf8) else { throw GitHubIssue.stale }
        return result
    }

    private func contents<T: Decodable>(_ path: String, _ head: GitHubBranch) async throws -> T {
        guard path.isEmpty || Self.validPath(path) else { throw GitHubIssue.invalid("Ungültiger Dateipfad.") }
        let parts = path.isEmpty ? [] : path.components(separatedBy: "/")
        return try await call(["contents"] + parts, query: [.init(name: "ref", value: head.commit.sha)])
    }

    func directory(_ path: String, at head: GitHubBranch) async throws -> [GitHubEntry] {
        let entries: [GitHubEntry] = try await contents(path, head)
        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func read(_ path: String, head: GitHubBranch) async throws -> GitHubEntry {
        let file: GitHubEntry = try await contents(path, head)
        guard file.isTextCandidate, file.path.utf8.elementsEqual(path.utf8) else { throw GitHubIssue.stale }
        return file
    }

    func text(_ entry: GitHubEntry, at head: GitHubBranch) async throws -> String {
        guard entry.isTextCandidate else { throw GitHubIssue.invalid("Keine unterstützte Textdatei.") }
        let file = try await read(entry.path, head: head)
        guard file.sha == entry.sha else { throw GitHubIssue.stale }
        return try file.text()
    }

    func runs(_ head: GitHubBranch) async throws -> [GitHubRun] {
        struct Runs: Decodable { let workflow_runs: [GitHubRun] }
        let result: Runs = try await call(["actions", "runs"], query: [
            .init(name: "branch", value: head.name), .init(name: "per_page", value: "10")
        ])
        return result.workflow_runs
    }

    private func verify(_ repo: GitHubRepository, _ head: GitHubBranch, workingBranch: Bool, publishing: [String]) async throws {
        guard let token, !token.isEmpty, !workingBranch || head.editable(in: repo) else { throw GitHubIssue.readonly }
        if publishing.contains(where: { $0.contains(token) }) {
            throw GitHubIssue.invalid("Die Änderung enthält dein GitHub-Token. Entferne es vor dem Senden.")
        }
        guard try await repository() == repo, try await branch(head.name) == head else { throw GitHubIssue.stale }
    }

    func create(_ name: String, from head: GitHubBranch, in repo: GitHubRepository) async throws {
        guard Self.validBranch(name), name.caseInsensitiveCompare(repo.default_branch) != .orderedSame,
              name != head.name else { throw GitHubIssue.invalid("Gib einen neuen gültigen Branch-Namen ein.") }
        try await verify(repo, head, workingBranch: false, publishing: [name])
        struct Reference: Decodable { let ref: String }
        let ref = "refs/heads/" + name
        let response: Reference = try await call(["git", "refs"], method: "POST", values: ["ref": ref, "sha": head.commit.sha])
        guard response.ref == ref else { throw GitHubIssue.malformed }
    }

    func commit(_ edit: GitHubEdit, at head: GitHubBranch, in repo: GitHubRepository) async throws -> String {
        try edit.check()
        try await verify(repo, head, workingBranch: true, publishing: [edit.text, edit.message, edit.path])
        do {
            let current = try await read(edit.path, head: head)
            guard current.sha == edit.sha else { throw GitHubIssue.stale }
        } catch GitHubIssue.http(404) {
            if edit.sha != nil { throw GitHubIssue.stale }
        }
        struct Response: Decodable { let commit: GitHubBranch.Commit }
        let result: Response = try await call(["contents"] + edit.path.components(separatedBy: "/"),
                                              method: "PUT", values: edit.body(branch: head.name))
        return result.commit.sha
    }

    func pullRequest(title: String, head: GitHubBranch, in repo: GitHubRepository) async throws -> Int {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 200 else {
            throw GitHubIssue.invalid("Der Titel braucht 1 bis 200 Zeichen.")
        }
        try await verify(repo, head, workingBranch: true, publishing: [title])
        struct Pull: Decodable { let number: Int }
        let response: Pull = try await call(["pulls"], method: "POST", values: [
            "title": title, "head": head.name, "base": repo.default_branch
        ])
        return response.number
    }
}
