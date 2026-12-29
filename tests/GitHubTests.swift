import Foundation

private final class Fixtures {
    private var responses: [(String, String, Int, Data)] = []
    private(set) var changes: [[String: String]] = []
    private let auth: Bool

    init(auth: Bool = true) { self.auth = auth }

    func add(_ suffix: String, _ body: String, status: Int = 200, method: String = "GET") {
        responses.append((method, suffix, status, Data(body.utf8)))
    }

    func fetch(_ request: URLRequest) async throws -> (Data, Int) {
        precondition(!responses.isEmpty, "Unexpected request")
        let (method, suffix, status, body) = responses.removeFirst()
        precondition(request.httpMethod == method)
        precondition(request.url?.absoluteString == "https://api.github.com/repos/example/project" + suffix)
        let header = request.value(forHTTPHeaderField: "Authorization")
        precondition(auth ? header == "Bearer fixture-only" : header == nil)
        if method != "GET" {
            let change = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
            changes.append(change)
        }
        return (body, status)
    }

    func check(_ changes: Int) {
        precondition(responses.isEmpty)
        precondition(self.changes.count == changes)
    }
}

@main
struct GitHubTests {
    private static let repoData = #"{"id":42,"full_name":"example/project","private":false,"default_branch":"main"}"#
    private static let branchData = #"{"name":"work/ios","commit":{"sha":"a123"},"protected":false}"#
    private static let fileData = #"{"type":"file","name":"Datei a.txt","path":"docs/Datei a.txt","sha":"b456","size":2,"content":"SGk=\n","encoding":"base64"}"#
    private static let filePath = "/contents/docs/Datei%20a.txt"
    private static let branchPath = "/branches/work%2Fios"

    static func main() async throws {
        let slug = try GitHubAPI.repositoryName("https://github.com/example/project.git")
        precondition(slug == "example/project")
        for input in ["https://example.net/test/a", "a/..", "../repo", "//api.github.com", "owner/test?secret", "a/b/c"] {
            precondition((try? GitHubAPI.repositoryName(input)) == nil)
        }
        for input in ["", "/", "../private", "x//file", ".git/config", "folder\\file", "x/./y", "x\nbad"] {
            precondition(!GitHubAPI.validPath(input))
        }
        for input in ["", "a..b", "refs/heads/main", ".x", "a/.bad", "x?", "a~b", "a b", "a@{b", "bad.lock"] {
            precondition(!GitHubAPI.validBranch(input))
        }
        precondition(GitHubAPI.validBranch("work/ios"))
        let diff = GitHubDifference(old: "Eins\nZwei\nEnde", new: "Eins\n2\nEnde")
        precondition(diff.firstLine == 2 && diff.removed == "− Zwei" && diff.inserted == "+ 2")
        let newline = GitHubDifference(old: "test", new: "test\n")
        precondition(newline.additions == 1 && newline.removals == 0)
        let windows = GitHubDifference(old: "test\r\n", new: "test\n")
        precondition(windows.removals == 1 && windows.removed == "− test␍")

        let publicMock = Fixtures(auth: false)
        let publicAPI = try GitHubAPI(repository: slug, token: nil, transport: publicMock.fetch)
        publicMock.add("", repoData)
        publicMock.add(branchPath, branchData)
        publicMock.add("/contents/docs?ref=a123", "[" + fileData + "]")
        publicMock.add(filePath + "?ref=a123", fileData)
        publicMock.add("/actions/runs?branch=work/ios&per_page=10",
                       #"{"workflow_runs":[{"id":1,"run_number":2,"name":"Build","status":"completed","conclusion":"success","head_sha":"a123"}]}"#)
        let repo = try await publicAPI.repository()
        let head = try await publicAPI.branch("work/ios")
        let entries = try await publicAPI.directory("docs", at: head)
        let file = try await publicAPI.text(entries[0], at: head)
        let runs = try await publicAPI.runs(head)
        precondition(file == "Hi" && runs.first?.state == "Erfolgreich")
        publicMock.add("", "{}", status: 301)
        do {
            _ = try await publicAPI.repository()
            fatalError("Redirect was accepted")
        } catch GitHubIssue.http(301) {}
        let edit = GitHubEdit(path: "docs/Datei a.txt", sha: "b456", original: file, text: "Grüße", message: "Text ändern")
        do {
            _ = try await publicAPI.commit(edit, at: head, in: repo)
            fatalError("Anonymous write")
        } catch GitHubIssue.readonly {}
        publicMock.check(0)

        let mock = Fixtures()
        let api = try GitHubAPI(repository: slug, token: "fixture-only", transport: mock.fetch)
        for forbidden in [GitHubBranch(name: "main", commit: head.commit, protected: false),
                          GitHubBranch(name: "release", commit: head.commit, protected: true)] {
            do {
                _ = try await api.commit(edit, at: forbidden, in: repo)
                fatalError("Default/protected branch write")
            } catch GitHubIssue.readonly {}
        }
        let secret = GitHubEdit(path: "doc.txt", sha: nil, original: nil, text: "fixture-only", message: "Test")
        do {
            _ = try await api.commit(secret, at: head, in: repo)
            fatalError("Published credential")
        } catch GitHubIssue.invalid(_) {}

        mock.add("", repoData.replacingOccurrences(of: "main", with: "work/ios"))
        do {
            _ = try await api.commit(edit, at: head, in: repo)
            fatalError("Changed default branch")
        } catch GitHubIssue.stale {}
        mock.add("", repoData)
        mock.add(branchPath, branchData.replacingOccurrences(of: "a123", with: "a999"))
        do {
            _ = try await api.commit(edit, at: head, in: repo)
            fatalError("Stale branch")
        } catch GitHubIssue.stale {}
        mock.add("", repoData)
        mock.add(branchPath, branchData)
        mock.add(filePath + "?ref=a123", fileData.replacingOccurrences(of: "b456", with: "b999"))
        do {
            _ = try await api.commit(edit, at: head, in: repo)
            fatalError("Stale blob")
        } catch GitHubIssue.stale {}
        mock.check(0)

        mock.add("", repoData)
        mock.add(branchPath, branchData)
        mock.add(filePath + "?ref=a123", fileData)
        mock.add(filePath, #"{"commit":{"sha":"changed"}}"#, method: "PUT")
        let result = try await api.commit(edit, at: head, in: repo)
        precondition(result == "changed")
        let sent = mock.changes[0]
        precondition(sent["branch"] == "work/ios" && sent["sha"] == "b456")
        precondition(sent["content"] == Data(edit.text.utf8).base64EncodedString())

        let creation = GitHubEdit(path: "Test#1.md", sha: nil, original: nil, text: "Hallo", message: "Neue Datei")
        mock.add("", repoData)
        mock.add(branchPath, branchData)
        mock.add("/contents/Test%231.md?ref=a123", "{}", status: 404)
        mock.add("/contents/Test%231.md", #"{"commit":{"sha":"created"}}"#, status: 201, method: "PUT")
        _ = try await api.commit(creation, at: head, in: repo)
        precondition(mock.changes[1]["sha"] == nil)

        mock.add("", repoData)
        mock.add(branchPath, branchData)
        mock.add("/git/refs", #"{"ref":"refs/heads/work/another"}"#, status: 201, method: "POST")
        try await api.create("work/another", from: head, in: repo)
        precondition(mock.changes[2] == ["ref":"refs/heads/work/another", "sha":"a123"])

        mock.add("", repoData)
        mock.add(branchPath, branchData)
        mock.add("/pulls", #"{"number":37}"#, status: 201, method: "POST")
        let number = try await api.pullRequest(title: "Review", head: head, in: repo)
        precondition(number == 37)
        precondition(mock.changes[3] == ["title":"Review","head":"work/ios","base":"main"])
        mock.check(4)
        print("OK: GitHub API offline tests, read-only access, branch and SHA guards, edit, create, PR, Actions, diff")
    }
}
