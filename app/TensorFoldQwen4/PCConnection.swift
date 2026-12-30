import SwiftUI
import CryptoKit
import Security
import Foundation

private struct PCProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private struct PCPair {
    let host: String
    let pin: String
    let token: String
    var code: String { "TF1|\(host)|18443|\(pin)|\(token)" }

    init?(_ code: String) {
        let fields = code.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
        guard fields.count == 5, fields[0] == "TF1", fields[2] == "18443",
              fields[3...4].allSatisfy({ field in
                  field.utf8.count == 64 && field.allSatisfy { "0123456789abcdef".contains($0) }
              }) else { return nil }
        let ip = fields[1].components(separatedBy: ".").compactMap { UInt8($0) }
        guard ip.count == 4, ip.map({ String($0) }).joined(separator: ".") == fields[1],
              ip[0] == 10 || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 172 && (16...31).contains(ip[1])) else { return nil }
        host = fields[1]
        pin = fields[3]
        token = fields[4]
    }

    private init(host: String, pin: String, token: String) {
        self.host = host
        self.pin = pin
        self.token = token
    }

    func claim() async throws -> PCPair {
        let secret = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        let result = try await request("pair", body: ["token": secret])
        guard result["paired"] as? Bool == true else { throw PCProblem("Kopplung fehlgeschlagen.") }
        return PCPair(host: host, pin: pin, token: secret)
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "TensorFold") + ".pc",
         kSecAttrAccount as String: "pair"]
    }

    static func load() -> PCPair? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let bytes = item as? Data else { return nil }
        return PCPair(String(decoding: bytes, as: UTF8.self))
    }

    func store() throws {
        let values: [String: Any] = [
            kSecValueData as String: Data(code.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let match = Self.query
        let status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let item = match.merging(values) { _, value in value }
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return }
        } else if status == errSecSuccess { return }
        throw PCProblem("Der Schlüsselbund konnte den PC-Code nicht speichern. Prüfe die Signierung der App.")
    }

    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw PCProblem("PC-Code konnte nicht aus dem Schlüsselbund gelöscht werden.")
        }
    }

    func request(_ route: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: "https://\(host):18443/\(route)") else { throw PCProblem("Ungültige Adresse.") }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = route == "chat" ? 260 : 20
        let session = URLSession(configuration: config, delegate: PCTrust(host: host, pin: pin), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: config.timeoutIntervalForResource)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw PCProblem("PC nicht erreichbar oder Zertifikat geändert. Prüfe WLAN, lokalen Netzwerkzugriff und den aktuellen PC-Code.")
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401, 403: throw PCProblem("Zugriff verweigert. Kopple den PC erneut.")
        case 413: throw PCProblem("Der Chat ist zu groß. Starte einen kürzeren Chat.")
        case 429: throw PCProblem("Der PC verarbeitet gerade eine andere Anfrage.")
        case 502: throw PCProblem("Keine Antwort von Ollama. Prüfe Ollama und dein Modell am PC.")
        default: throw PCProblem("Anfrage abgelehnt. Aktualisiere die Liste am iPhone.")
        }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PCProblem("Ungültige Antwort vom PC.")
        }
        return result
    }
}

private final class PCTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let host: String
    private let pin: String
    init(host: String, pin: String) {
        self.host = host
        self.pin = pin
        super.init()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == host,
              let trust = space.serverTrust, accepts(trust) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func accepts(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map({ String(format: "%02x", $0) }).joined() == pin,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { return false }
        return true
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class PCConnection: ObservableObject {
    @Published var enabled = false
    @Published var model = "" {
        didSet { UserDefaults.standard.set(model, forKey: "pc.selectedModel") }
    }
    @Published private(set) var models: [String] = []
    @Published private(set) var files: [String] = []
    @Published private var pair = PCPair.load()
    var host: String? { pair?.host }
    var pairingID: String? { pair?.pin }
    var ready: Bool { pair != nil && models.contains(model) && !model.isEmpty }

    func connect(code: String) async throws {
        if !code.isEmpty {
            guard let bootstrap = PCPair(code) else {
                throw PCProblem("Füge den vollständigen Code aus dem PC-Fenster ein.")
            }
            let claimed = try await bootstrap.claim()
            try claimed.store()
            enabled = false
            models = []
            files = []
            pair = claimed
        }
        guard let candidate = pair else { throw PCProblem("Kopple deinen PC zuerst.") }
        let info = try await candidate.request("models")
        let listing = try await candidate.request("files")
        guard let names = info["models"] as? [String], let shared = listing["files"] as? [String] else {
            throw PCProblem("Unerwartete Antwort. Aktualisiere den PC-Begleiter.")
        }
        try Task.checkCancellation()
        guard candidate.pin == pair?.pin else { throw PCProblem("Kopplung hat sich geändert.") }
        let saved = UserDefaults.standard.string(forKey: "pc.selectedModel") ?? ""
        if !names.contains(model) { enabled = false }
        pair = candidate
        models = names.sorted()
        files = shared.sorted()
        model = models.contains(saved) ? saved : (models.first ?? "")
    }

    func disconnect() throws {
        enabled = false
        try PCPair.forget()
        pair = nil
        files = []
        models = []
        model = ""
    }

    func document(_ name: String) async throws -> AttachedDocument {
        guard let pair, files.contains(name) else { throw PCProblem("Datei nicht freigegeben.") }
        let response = try await pair.request("file", body: ["name": name])
        guard pairingID == pair.pin else { throw PCProblem("Die PC-Verbindung hat sich geändert.") }
        guard let text = response["text"] as? String, text.utf8.count <= 120000 else {
            throw PCProblem("Die Datei konnte nicht gelesen werden.")
        }
        return AttachedDocument(filename: name, text: text, pageCount: nil, wasTruncated: false)
    }

    func chat(system: String, messages: [(role: String, content: String)], approvedOnce: Bool = false) async throws -> String {
        guard enabled || approvedOnce, ready, let pair else { throw PCProblem("Verbinde zuerst deinen PC und wähle ein Modell.") }
        let selected = model
        var payload = messages.map { ["role": $0.role, "content": $0.content] }
        if !system.isEmpty { payload.insert(["role": "system", "content": system], at: 0) }
        let response = try await pair.request("chat", body: ["model": selected, "messages": payload])
        guard enabled || approvedOnce, pairingID == pair.pin, model == selected else { throw PCProblem("Die PC-Verbindung hat sich geändert.") }
        guard let text = response["text"] as? String, !text.isEmpty else { throw PCProblem("Die Antwort war leer.") }
        return text
    }
}

struct PCConnectionView: View {
    @EnvironmentObject var engine: EngineManager

    var body: some View {
        PCSettings(pc: engine.pc)
    }
}

private struct PCSettings: View {
    @EnvironmentObject var engine: EngineManager
    @ObservedObject var pc: PCConnection
    @State private var code = ""
    @State private var status = ""
    @State private var working = false

    var body: some View {
        Form {
            Section {
                SecureField("PC-Code einfügen", text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(code.isEmpty && pc.host != nil ? "Verbindung aktualisieren" : "PC koppeln") {
                    perform {
                        let input = code
                        code = ""
                        try await pc.connect(code: input)
                        status = pc.models.isEmpty ? "Verbunden. Installiere ein lokales Modell in Ollama." : "Verbindung geprüft."
                    }
                }
                .disabled(code.isEmpty && pc.host == nil)
                if working { ProgressView() }
                if !status.isEmpty { Text(status).font(.footnote) }
                if let host = pc.host {
                    LabeledContent("Gekoppelt", value: host)
                    Button("Kopplung löschen", role: .destructive) {
                        perform {
                            try pc.disconnect()
                            code = ""
                            status = "Kopplung gelöscht."
                        }
                    }
                }
            } header: {
                Label("Windows-PC", systemImage: "desktopcomputer")
            } footer: {
                Text("Starte TensorFold-PC.cmd mit Ollama im selben privaten WLAN. Pro Start lässt sich ein iPhone koppeln. Halte den Einmalcode geheim.")
            }
            if pc.ready {
                Section {
                    Picker("Modell", selection: $pc.model) {
                        ForEach(pc.models, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Chats vom PC beantworten lassen", isOn: $pc.enabled)
                } footer: {
                    Text("Der PC erhält deine neue Anfrage, den reinen Text der letzten 16 Nachrichten ohne frühere Anhänge, Systemanweisungen und relevante persönliche Notizen. Den Text des aktuell angehängten Dokuments sendest du nach Bestätigung mit. Nach einem App-Neustart musst du die Verbindung erneut prüfen und aktivieren.")
                }
            }
            if !pc.files.isEmpty {
                Section {
                    ForEach(pc.files, id: \.self) { name in
                        Button {
                            let chat = engine.activeThreadId
                            perform {
                                let doc = try await pc.document(name)
                                guard chat == engine.activeThreadId, engine.isUnlocked else { throw PCProblem("Öffne den gewünschten Chat und wähle die Datei erneut aus.") }
                                guard engine.composerDocument == nil else { throw PCProblem("Entferne zuerst den bisherigen Anhang im Chat.") }
                                engine.composerDocument = doc
                                status = "\(name) wurde als Entwurf angehängt."
                            }
                        } label: {
                            Label(name, systemImage: "paperclip")
                        }.disabled(engine.composerDocument != nil)
                    }
                } header: {
                    Text("PC-Datei an den Chat anhängen")
                } footer: {
                    Text(engine.composerDocument == nil ? "Nur freigegebene Textdateien. Du sendest die Nachricht selbst." : "Dein Chat hat bereits einen Anhang.")
                }
            }
        }
        .disabled(working || engine.isGenerating)
        .navigationTitle("PC verbinden")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        working = true
        status = ""
        Task { @MainActor in
            defer { working = false }
            do { try await action() }
            catch { status = error.localizedDescription }
        }
    }
}
