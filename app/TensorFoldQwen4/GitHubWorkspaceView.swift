import SwiftUI
import Security
import Foundation

private enum GitHubKeychain {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "TensorFold") + ".github",
         kSecAttrAccount as String: "api.github.com"]
    }

    static func read() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data, let value = String(data: bytes, encoding: .utf8) else {
            throw GitHubIssue.invalid("Schlüsselbund nicht verfügbar. Prüfe die App-Signierung.")
        }
        return value
    }

    static func save(_ input: String) throws {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("github_pat_"), (25...512).contains(value.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
            throw GitHubIssue.invalid("Füge ein feingranulares persönliches GitHub-Token ein.")
        }
        let values: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let result = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if result == errSecSuccess { return }
        if result == errSecItemNotFound {
            let item = query.merging(values) { _, v in v }
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return }
        }
        throw GitHubIssue.invalid("Token konnte nicht im Schlüsselbund gespeichert werden. Prüfe die App-Signierung.")
    }

    static func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw GitHubIssue.invalid("Token konnte nicht gelöscht werden.")
        }
    }
}

struct GitHubSelection: Hashable {
    let name: String
    let authenticated: Bool

    func client() throws -> GitHubAPI {
        if authenticated {
            guard let token = try GitHubKeychain.read() else { throw GitHubIssue.invalid("Hinterlege zuerst ein GitHub-Token.") }
            return try GitHubAPI(repository: name, token: token)
        }
        return try GitHubAPI(repository: name, token: nil)
    }
}

struct GitHubWorkspaceView: View {
    @State private var repo = "FaZeOfSaHeL/TensorFold"
    @State private var token = ""
    @State private var saved = false
    @State private var status = ""
    @State private var target: GitHubSelection?
    @State private var deleting = false

    var body: some View {
        Form {
            Section {
                TextField("Eigentümer/Repository", text: $repo)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Button { open(false) } label: { Label("Öffentlich lesen", systemImage: "book") }
                if saved {
                    Button { open(true) } label: { Label("Mit Token öffnen", systemImage: "key") }
                        .disabled(!token.isEmpty)
                }
            } header: {
                Text("GitHub-Repository")
            } footer: {
                Text("Erst beim Öffnen fragt TensorFold GitHub ab. Öffentlich lesen funktioniert ohne Anmeldung. Die App hat keinen Zugriff auf die GitHub-Verbindung deines ChatGPT-Kontos.")
            }
            if !status.isEmpty { Section { Text(status).font(.callout) } }
            Section {
                SecureField(saved ? "Neues Token" : "Persönliches Token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                Button(saved ? "Token ersetzen" : "Token speichern") {
                    do {
                        try GitHubKeychain.save(token)
                        token = ""
                        saved = true
                        status = "Token im Schlüsselbund gespeichert. GitHub prüft die Berechtigungen beim Zugriff."
                    } catch { status = error.localizedDescription }
                }.disabled(token.isEmpty)
                if saved {
                    Button("Token vom iPhone löschen", role: .destructive) { deleting = true }
                }
                if let url = URL(string: "https://github.com/settings/personal-access-tokens/new") {
                    Link("Feingranulares Token auf GitHub erstellen", destination: url)
                }
            } header: {
                Text("Zugriff für private Repos und Änderungen")
            } footer: {
                Text("Wähle nur das benötigte Repository und eine kurze Laufzeit. Zum Bearbeiten brauchst du Contents mit Schreibzugriff. Für Pull Requests zusätzlich Pull requests mit Schreibzugriff und für Build-Details Actions mit Lesezugriff. Das Token bleibt auf diesem Gerät im Schlüsselbund. Gib es nie im Chat ein.")
            }
        }
        .navigationTitle("GitHub")
        .navigationDestination(item: $target) { selection in GitHubBrowser(selection: selection) }
        .onAppear {
            do { saved = try GitHubKeychain.read() != nil }
            catch { saved = false; status = error.localizedDescription }
        }
        .onDisappear { token = "" }
        .alert("Token vom iPhone löschen?", isPresented: $deleting) {
            Button("Löschen", role: .destructive) {
                do {
                    try GitHubKeychain.remove()
                    token = ""
                    saved = false
                    status = "Token vom iPhone entfernt. Du kannst es auch auf GitHub widerrufen."
                } catch { status = error.localizedDescription }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Das Token bleibt auf GitHub gültig, bis du es dort widerrufst oder es abläuft.") }
    }

    private func open(_ authenticated: Bool) {
        do {
            status = ""
            target = GitHubSelection(name: try GitHubAPI.repositoryName(repo), authenticated: authenticated)
        } catch { status = error.localizedDescription }
    }
}

struct GitHubDocument: Identifiable {
    let id = UUID()
    let selection: GitHubSelection
    let repo: GitHubRepository
    let head: GitHubBranch
    let path: String
    let original: String?
    let sha: String?
    var writable: Bool { selection.authenticated && head.editable(in: repo) }
}

private enum GitHubBrowserQuestion: String, Identifiable {
    case branch, pull
    var id: String { rawValue }
}

private struct GitHubBrowser: View {
    let selection: GitHubSelection
    @State private var repo: GitHubRepository?
    @State private var head: GitHubBranch?
    @State private var branches: [GitHubBranch] = []
    @State private var moreBranches = false
    @State private var page = 1
    @State private var path = ""
    @State private var entries: [GitHubEntry] = []
    @State private var runs: [GitHubRun]?
    @State private var editor: GitHubDocument?
    @State private var busy = false
    @State private var errorText = ""
    @State private var note = ""
    @State private var branchDraft = ""
    @State private var pullTitle = ""
    @State private var question: GitHubBrowserQuestion?
    @State private var pullLink: URL?
    @State private var commitLink: URL?

    var body: some View {
        List {
            if busy { ProgressView("GitHub wird abgefragt …") }
            if !errorText.isEmpty { Text(errorText).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
            if !note.isEmpty { Text(note).font(.callout).textSelection(.enabled) }
            if let commitLink { Link("Commit auf GitHub ansehen", destination: commitLink) }
            if let pullLink { Link("Pull Request auf GitHub ansehen", destination: pullLink) }
            if let repo, let head {
                branchSection(repo, head)
                if selection.authenticated { writeSection(repo, head) }
                runSection(repo, head)
                directorySection(repo, head)
            } else if !busy {
                Button("Erneut laden") { refresh() }
            }
        }
        .disabled(busy)
        .navigationTitle(selection.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .toolbar {
            Button { refresh() } label: { Label("Neu laden", systemImage: "arrow.clockwise") }
                .disabled(busy)
        }
        .onAppear { if repo == nil && !busy { refresh() } }
        .sheet(item: $editor) { document in
            GitHubFileEditor(document: document) { sha in
                note = "Commit \(sha.prefix(9)) gespeichert."
                commitLink = URL(string: document.repo.web + "/commit/" + sha)
                refresh()
            }
        }
        .alert(item: $question) { item in confirmation(item) }
    }

    private func branchSection(_ repo: GitHubRepository, _ head: GitHubBranch) -> some View {
        Section {
            LabeledContent("Repository", value: repo.isPrivate ? "Privat" : "Öffentlich")
            Menu {
                ForEach(branches, id: \.name) { branch in
                    Button(branch.name) { refresh(branch: branch.name) }
                }
            } label: {
                Label(head.name, systemImage: "arrow.triangle.branch")
            }
            if moreBranches {
                Button("Weitere Branches laden") {
                    perform {
                        let list = try await selection.client().branches(page: page + 1)
                        page += 1
                        moreBranches = list.count == 100
                        let known = Set(branches.map(\.name))
                        branches.append(contentsOf: list.filter { !known.contains($0.name) })
                    }
                }
            }
            LabeledContent("Stand", value: String(head.commit.sha.prefix(9)))
                .font(.footnote.monospaced())
        } header: {
            Text("Branch auswählen")
        } footer: {
            if !selection.authenticated { Text("Öffentlicher Lesezugriff. Öffne das Repository mit Token, um es zu bearbeiten.") }
            else if !head.editable(in: repo) { Text("Standardbranch und geschützte Branches bleiben schreibgeschützt. Erstelle einen Arbeitsbranch oder wähle einen bestehenden aus.") }
        }
    }

    private func writeSection(_ repo: GitHubRepository, _ head: GitHubBranch) -> some View {
        Section {
            TextField("Neuer Branch, etwa feature/meine-idee", text: $branchDraft)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Branch aus \(head.name) erstellen …") { question = .branch }
                .disabled(!GitHubAPI.validBranch(branchDraft) || branchDraft == repo.default_branch || branchDraft == head.name)
            if head.editable(in: repo) {
                TextField("Titel des Pull Requests", text: $pullTitle)
                Button("Pull Request nach \(repo.default_branch) öffnen …") { question = .pull }
                    .disabled(pullTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("Zusammenarbeiten")
        } footer: {
            Text("Ein Pull Request schlägt alle Änderungen des Branches zur Prüfung vor. TensorFold führt ihn nicht zusammen.")
        }
    }

    private func runSection(_ repo: GitHubRepository, _ head: GitHubBranch) -> some View {
        Section("GitHub Actions") {
            Button(runs == nil ? "Build-Status anzeigen" : "Builds aktualisieren") {
                perform { runs = try await selection.client().runs(head) }
            }
            if let runs {
                if runs.isEmpty { Text("Keine Läufe für diesen Branch.").foregroundStyle(.secondary) }
                ForEach(runs) { run in
                    if let url = URL(string: repo.web + "/actions/runs/" + String(run.id)) {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(run.name ?? "Workflow") #\(run.run_number)")
                                Text("\(run.state) · \(run.head_sha.prefix(9))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func directorySection(_ repo: GitHubRepository, _ head: GitHubBranch) -> some View {
        Section {
            if !path.isEmpty {
                Button { navigate(path.components(separatedBy: "/").dropLast().joined(separator: "/"), head) } label: {
                    Label("Übergeordneter Ordner", systemImage: "arrow.up")
                }
            }
            if selection.authenticated && head.editable(in: repo) {
                Button {
                    editor = GitHubDocument(selection: selection, repo: repo, head: head,
                                             path: path.isEmpty ? "" : path + "/", original: nil, sha: nil)
                } label: { Label("Neue Textdatei", systemImage: "doc.badge.plus") }
            }
            ForEach(entries, id: \.path) { file in
                Button {
                    if file.isDirectory { navigate(file.path, head) }
                    else {
                        perform {
                            let text = try await selection.client().text(file, at: head)
                            editor = GitHubDocument(selection: selection, repo: repo, head: head,
                                                     path: file.path, original: text, sha: file.sha)
                        }
                    }
                } label: {
                    HStack {
                        Label(file.name, systemImage: file.isDirectory ? "folder" : "doc.text")
                        Spacer()
                        if !file.isDirectory {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!file.isDirectory && !file.isTextCandidate)
            }
        } header: {
            Text(path.isEmpty ? "Dateien" : path).textCase(nil)
        } footer: {
            Text("UTF-8-Text bis 120.000 Byte. Die GitHub-Ordneransicht liefert höchstens 1.000 Einträge pro Verzeichnis.")
        }
    }

    private func confirmation(_ item: GitHubBrowserQuestion) -> Alert {
        guard let repo, let head else { return Alert(title: Text("Lade den Branch erneut.")) }
        let create = item == .branch
        let target = create ? branchDraft : pullTitle
        let operation = create
            ? "Neuer Branch „\(target)“ aus \(head.name) bei \(head.commit.sha.prefix(9))."
            : "„\(target)“ schlägt alle Änderungen von \(head.name) nach \(repo.default_branch) vor."
        let privacy = repo.isPrivate ? "Privates Repository" : "Öffentlich sichtbar"
        return Alert(title: Text(create ? "Branch erstellen?" : "Pull Request veröffentlichen?"),
                     message: Text("\(repo.full_name) · \(privacy)\n\(operation)\nDies kann GitHub Actions auslösen."),
                     primaryButton: .default(Text(create ? "Erstellen" : "Veröffentlichen")) {
            perform {
                let api = try selection.client()
                if create {
                    try await api.create(target, from: head, in: repo)
                    branchDraft = ""
                    note = "Branch \(target) erstellt."
                    try await load(branch: target, directory: "")
                } else {
                    let number = try await api.pullRequest(title: target, head: head, in: repo)
                    pullTitle = ""
                    note = "Pull Request #\(number) erstellt."
                    pullLink = URL(string: repo.web + "/pull/" + String(number))
                }
            }
        }, secondaryButton: .cancel(Text("Abbrechen")))
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        errorText = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { errorText = error.localizedDescription }
        }
    }

    private func refresh(branch: String? = nil) {
        let requested = branch ?? head?.name
        let directory = branch == nil ? path : ""
        perform { try await load(branch: requested, directory: directory) }
    }

    private func load(branch: String?, directory: String) async throws {
        let api = try selection.client()
        let info = try await api.repository()
        let current = try await api.branch(branch ?? info.default_branch)
        var list = try await api.branches()
        let files = try await api.directory(directory, at: current)
        moreBranches = list.count == 100
        if !list.contains(where: { $0.name == current.name }) { list.insert(current, at: 0) }
        if !list.contains(where: { $0.name == info.default_branch }) {
            list.insert(try await api.branch(info.default_branch), at: 0)
        }
        page = 1
        repo = info
        head = current
        branches = list
        path = directory
        entries = files
        runs = nil
    }

    private func navigate(_ directory: String, _ head: GitHubBranch) {
        perform {
            entries = try await selection.client().directory(directory, at: head)
            path = directory
        }
    }
}
