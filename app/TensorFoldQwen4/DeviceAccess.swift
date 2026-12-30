import SwiftUI
import EventKit
import AVFoundation
import Photos
import Speech
import UniformTypeIdentifiers

/// One security scope, kept in memory only. Neither paths nor bookmarks are
/// exposed to ToolRuntime. Only user-selected excerpts enter the composer.
@MainActor
final class DeviceAccess: ObservableObject {
    enum Mode: String, CaseIterable {
        case off = "Aus"
        case ask = "Nachfragen"
        case all = "Alle iOS-Freigaben"
    }

    @Published private(set) var mode: Mode = .ask
    @Published private(set) var folder: DeviceFolder?
    @Published private(set) var vault: DeviceFolder?
    @Published private(set) var session = UUID()

    func setMode(_ value: Mode) {
        mode = value
        if value == .off { endSession() }
    }

    func disconnect() {
        let previous = folder
        folder = nil
        previous?.root.stopAccessingSecurityScopedResource()
    }

    func disconnectVault() {
        let previous = vault
        vault = nil
        previous?.root.stopAccessingSecurityScopedResource()
    }

    func endSession() {
        session = UUID()
        disconnect()
        disconnectVault()
        if mode == .all { mode = .ask }
    }

    func connect(_ url: URL, asVault: Bool = false) throws {
        guard mode != .off, url.isFileURL, url.startAccessingSecurityScopedResource() else {
            throw CocoaError(.fileReadNoPermission)
        }
        do {
            let grant = DeviceFolder(root: url)
            _ = try grant.checked([], directory: true)
            if asVault {
                disconnectVault()
                vault = grant
            } else {
                disconnect()
                folder = grant
            }
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
    }
}

struct DeviceFolder: Identifiable, Sendable {
    let id = UUID()
    let root: URL

    struct Entry: Identifiable, Sendable {
        let name: String
        let directory: Bool
        var id: String { name }
    }
    struct Page: Sendable {
        var entries = [Entry]()
        var skipped = 0
        var truncated = false
    }

    /// Validate every ancestor on each use, including immediately before
    /// passing a file to the existing document reader. Never follow aliases.
    func checked(_ components: [String], directory: Bool) throws -> URL {
        guard root.isFileURL, components.count <= 32 else { throw CocoaError(.fileReadNoPermission) }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isAliasFileKey,
                                        .isSymbolicLinkKey, .isPackageKey, .isHiddenKey]
        var url = root
        for index in 0...components.count {
            if index > 0 {
                let part = components[index - 1]
                guard !part.isEmpty, !part.hasPrefix("."), !part.contains("/"), !part.contains("\\"),
                      part.rangeOfCharacter(from: .controlCharacters) == nil else { throw CocoaError(.fileReadNoPermission) }
                url = url.appendingPathComponent(part)
            }
            url.removeAllCachedResourceValues()
            let info = try url.resourceValues(forKeys: keys)
            let wantsFolder = index < components.count || directory
            guard info.isSymbolicLink != true, info.isAliasFile != true, info.isPackage != true,
                  index == 0 || info.isHidden != true,
                  (wantsFolder ? info.isDirectory == true : info.isRegularFile == true) else {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        let actual = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let base = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard actual == base + components else { throw CocoaError(.fileReadNoPermission) }
        return url
    }

    func contents(_ components: [String], limit: Int = 500) throws -> Page {
        let url = try checked(components, directory: true)
        var readError: Error?
        guard let iterator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                                                 .isAliasFileKey, .isPackageKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants],
            errorHandler: { _, error in readError = error; return false }
        ) else { throw CocoaError(.fileReadNoPermission) }
        var page = Page()
        for case let file as URL in iterator {
            try Task.checkCancellation()
            guard page.entries.count + page.skipped < max(1, min(8192, limit)) else { page.truncated = true; break }
            guard let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey,
                                                                  .isSymbolicLinkKey, .isAliasFileKey, .isPackageKey]),
                  values.isDirectory == true || values.isRegularFile == true,
                  values.isSymbolicLink != true, values.isAliasFile != true, values.isPackage != true else {
                page.skipped += 1
                continue
            }
            page.entries.append(Entry(name: file.lastPathComponent, directory: values.isDirectory == true))
        }
        if let readError { throw readError }
        page.entries.sort { a, b in
            if a.directory != b.directory { return a.directory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return page
    }
}

private enum DeviceService: String, CaseIterable {
    case events = "Kalender"
    case reminders = "Erinnerungen"
    case microphone = "Mikrofon"
    case speech = "Spracherkennung"
    case camera = "Kamera"
    case photos = "Fotos"

    var reason: String {
        switch self {
        case .events: return "Termine für bis zu 30 Tage lesen. Dafür fragt iOS nach vollem Kalenderzugriff."
        case .reminders: return "Erinnerungen nach Bestätigung anlegen. iOS fragt dafür nach vollem Zugriff auf Erinnerungen."
        case .microphone: return "Aufnahme erst beim Start des Diktats im Chat."
        case .speech: return "Sprache für das lokale Diktat in Text umwandeln."
        case .camera: return "Im Chat selbst ein Foto aufnehmen und anhängen."
        case .photos: return "Die Fotoauswahl im Chat funktioniert auch ohne Zugriff auf die gesamte Mediathek."
        }
    }

    enum Status: String {
        case pending = "Nicht angefragt"
        case denied = "Abgelehnt"
        case restricted = "Eingeschränkt"
        case granted = "Erlaubt"
        case limited = "Auswahl"
        case write = "Nur Schreiben"
        case unknown = "Unbekannt"
    }

    var status: Status {
        switch self {
        case .events, .reminders:
            let status = EKEventStore.authorizationStatus(for: self == .events ? .event : .reminder)
            if status == .fullAccess { return .granted }
            if status == .writeOnly { return .write }
            if status == .restricted { return .restricted }
            if status == .denied { return .denied }
            return status == .notDetermined ? .pending : .unknown
        case .microphone, .camera:
            switch AVCaptureDevice.authorizationStatus(for: self == .camera ? .video : .audio) {
            case .authorized: return .granted
            case .notDetermined: return .pending
            case .restricted: return .restricted
            case .denied: return .denied
            @unknown default: return .unknown
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .granted
            case .notDetermined: return .pending
            case .restricted: return .restricted
            case .denied: return .denied
            @unknown default: return .unknown
            }
        case .photos:
            switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
            case .authorized: return .granted
            case .limited: return .limited
            case .notDetermined: return .pending
            case .restricted: return .restricted
            case .denied: return .denied
            @unknown default: return .unknown
            }
        }
    }

    @MainActor func request() async throws {
        switch self {
        case .events: _ = try await EKEventStore().requestFullAccessToEvents()
        case .reminders: _ = try await EKEventStore().requestFullAccessToReminders()
        case .microphone: _ = await AVAudioApplication.requestRecordPermission()
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .speech:
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                SFSpeechRecognizer.requestAuthorization { _ in done.resume() }
            }
        case .photos: break // Use the system PhotosPicker without requesting the entire library.
        }
    }
}

struct DeviceAccessView: View {
    @EnvironmentObject private var engine: EngineManager
    var body: some View {
        DeviceAccessPanel(access: engine.deviceAccess)
    }
}

private struct DeviceAccessPanel: View {
    @EnvironmentObject private var engine: EngineManager
    @ObservedObject var access: DeviceAccess
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var choosing = false
    @State private var confirmAll = false
    @State private var selectionSession = UUID()
    @State private var requesting: DeviceService?
    @State private var statuses: [DeviceService: DeviceService.Status] = [:]
    @State private var warning = ""

    var body: some View {
        List {
            scope
            if !engine.isTemporary {
                Section {
                    NavigationLink { PhoneLiveView(seed: "", access: access) } label: {
                        Label("iPhone Live", systemImage: "hand.tap")
                    }
                } footer: {
                    Text("Aktionen lokal planen, prüfen und im Vordergrund verfolgen. Für andere Apps stehen iOS-Übergaben und deine Kurzbefehle bereit.")
                }
            }
            files
            services
            tools
            Section {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: { Label("iOS-Einstellungen öffnen", systemImage: "gearshape") }
                Button("Sitzungsfreigaben beenden", role: .destructive) { change(.off) }
                    .disabled(access.mode == .off)
            } footer: {
                Text("Mit „Aus“ trennst du den Ordner und sperrst KI-Werkzeuge. Bereits angehängte Inhalte bleiben im Chat. Systemrechte entziehst du in den iOS-Einstellungen.")
            }
        }
        .navigationTitle("Gerätezugriff").navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: phase) { _, value in if value == .active { refresh() } }
        .onChange(of: access.session) { _, _ in confirmAll = false; choosing = false }
        .alert("Sitzung erweitern?", isPresented: $confirmAll) {
            Button("Abbrechen", role: .cancel) {}
            Button("Aktivieren") { if engine.isUnlocked { change(.all) } }
        } message: {
            Text("Das lokale Modell darf Datum, Uhrzeit, Zeitzone, Gerätemodell, iOS-Version, Akku, Wärmestatus und Arbeitsspeicher ohne weitere Rückfrage abrufen, wenn das Werkzeug eingeschaltet ist. Alle anderen Aktionen brauchen deine Bestätigung. iOS-Rechte wählst du einzeln aus.")
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            guard engine.isUnlocked, access.session == selectionSession, access.mode != .off else { return }
            do {
                try access.connect(result.get())
                warning = ""
            } catch let error as CocoaError where error.code == .userCancelled {
            } catch { warning = "Ordner nicht verfügbar. Wähle in „Dateien“ einen lesbaren Ordner aus." }
        }
    }

    private var scope: some View {
        Section {
            ForEach(DeviceAccess.Mode.allCases, id: \.self) { mode in
                Button {
                    if mode == .all && access.mode != .all { confirmAll = true }
                    else { change(mode) }
                } label: {
                    HStack {
                        Text(mode.rawValue).foregroundStyle(.primary)
                        Spacer()
                        if access.mode == mode { Image(systemName: "checkmark") }
                    }
                }.accessibilityAddTraits(access.mode == mode ? .isSelected : [])
            }
            Text("iOS schützt Systemdateien und private Daten anderer Apps. Du wählst einzelne Dateien, Ordner und Dienste aus. Einen zentralen Vollzugriff auf das iPhone gibt es hier nicht.")
                .font(.footnote).foregroundStyle(.secondary)
        } header: { Text("Diese Sitzung") } footer: {
            switch access.mode {
            case .off: Text("Die KI darf keine Werkzeuge verwenden. Manuelle Funktionen wie die Kamera im Chat bleiben verfügbar. Beim Neustart gilt „Nachfragen“.")
            case .ask: Text("Vor jedem KI-Werkzeug fragt TensorFold nach. iOS fordert nötige Rechte bei der ersten Verwendung an.")
            case .all: Text("Du kannst iOS-Rechte unten einzeln anfordern. Nur Geräteinfos sind ohne Rückfrage möglich. Im Hintergrund endet der erweiterte Modus.")
            }
        }
    }

    private var files: some View {
        Section {
            NavigationLink { ObsidianView() } label: { Label("Obsidian", systemImage: "diamond") }
            if let vault = access.vault {
                Button("Vault trennen · " + vault.root.lastPathComponent, role: .destructive) { access.disconnectVault() }
            }
            NavigationLink { DocumentImporterView() } label: { Label("Dateien auswählen", systemImage: "doc.badge.plus") }
                .disabled(engine.composerDocument != nil || engine.composerImage != nil)
            Button {
                selectionSession = access.session
                choosing = true
            } label: { Label(access.folder == nil ? "Ordner freigeben" : "Anderen Ordner auswählen", systemImage: "folder.badge.plus") }
                .disabled(access.mode == .off)
            if let folder = access.folder {
                NavigationLink {
                    DeviceFolderView(access: access, folder: folder, route: [])
                } label: { Label(folder.root.lastPathComponent, systemImage: "folder") }
                Button("Ordner trennen", role: .destructive) { access.disconnect() }
            }
            if !warning.isEmpty { Text(warning).font(.footnote).foregroundStyle(.orange) }
        } header: { Text("Dateien und Ordner") } footer: {
            Text("Beim manuellen Öffnen übernimmt „An Chat anhängen“ einen Auszug. Automatische Notizsuche steuerst du unter Obsidian. Der Ordner wird beim Wechsel in den Hintergrund getrennt. Bei Cloud-Dateien kann der Anbieter Daten nachladen.")
        }
    }

    private var services: some View {
        Section {
            ForEach(DeviceService.allCases, id: \.self) { service in
                let status = statuses[service] ?? .unknown
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent(service.rawValue, value: status.rawValue)
                    Text(service.reason).font(.footnote).foregroundStyle(.secondary)
                    if access.mode == .all && service != .photos && (status == .pending || status == .write) {
                        Button("Freigabe anfragen") { request(service) }
                            .buttonStyle(.bordered).disabled(requesting != nil)
                    }
                }
            }
            LabeledContent("Zwischenablage", value: "Pro Aktion")
            LabeledContent("Kurzbefehle", value: "Pro Start")
        } header: { Text("iOS-Berechtigungen") } footer: {
            Text("Das Öffnen dieser Ansicht liest keine Zwischenablage. iOS kann beim Einfügen erneut fragen. Ein Kurzbefehl kann Daten weitergeben oder weitere Aktionen auslösen. Prüfe vor dem Start Namen und Eingabe.")
        }
    }

    private var tools: some View {
        Section {
            Toggle("Lokale Werkzeuge", isOn: $engine.toolsEnabled)
            DisclosureGroup("Einzelne Werkzeuge") {
                ForEach(ToolCatalog.names.keys.sorted(), id: \.self) { key in
                    Toggle(ToolCatalog.names[key] ?? key, isOn: Binding(get: {
                        !engine.preferences.disabledTools.contains(key)
                    }, set: { enabled in
                        if enabled { engine.preferences.disabledTools.remove(key) }
                        else { engine.preferences.disabledTools.insert(key); engine.answerPermission(false) }
                    }))
                }
            }.disabled(!engine.toolsEnabled)
        } header: { Text("Gespeicherte Einstellungen") } footer: {
            Text("Diese Schalter bleiben nach einem Neustart erhalten. Sie gelten für unterstützte lokale Modelle. Ergebnisse von Werkzeugen können im Chat gespeichert werden. In temporären Chats, im PC-Modus und bei Dokumenten bleiben KI-Werkzeuge gesperrt.")
        }
        .onChange(of: engine.toolsEnabled) { _, enabled in if !enabled { engine.answerPermission(false) } }
    }

    private func change(_ mode: DeviceAccess.Mode) {
        guard mode != access.mode else { return }
        engine.answerPermission(false)
        if mode == .off { engine.obsidian.pause() }
        access.setMode(mode)
    }
    private func refresh() {
        statuses = Dictionary(uniqueKeysWithValues: DeviceService.allCases.map { ($0, $0.status) })
    }
    private func request(_ service: DeviceService) {
        guard access.mode == .all, engine.isUnlocked, requesting == nil else { return }
        requesting = service
        let session = access.session
        Task { @MainActor in
            defer { requesting = nil; refresh() }
            guard session == access.session, access.mode == .all, engine.isUnlocked else { return }
            do { try await service.request() }
            catch { warning = "Freigabe für \(service.rawValue) fehlgeschlagen. Prüfe die iOS-Einstellungen." }
        }
    }
}

private struct DeviceFolderView: View {
    @ObservedObject var access: DeviceAccess
    let folder: DeviceFolder
    let route: [String]
    @State private var page: DeviceFolder.Page?
    @State private var problem = ""
    @State private var filter = ""
    @State private var revision = UUID()

    var body: some View {
        List {
            if access.folder?.id != folder.id {
                Text("Die Ordnerfreigabe ist beendet. Wähle den Ordner erneut aus.")
            } else if !problem.isEmpty {
                Text(problem)
            } else if let page {
                if page.entries.isEmpty { Text("Keine lesbaren Dateien oder Unterordner.") }
                if page.truncated { Text("Die ersten 500 Einträge werden angezeigt. Weitere Dateien kannst du direkt über „Dateien auswählen“ öffnen.") }
                if page.skipped > 0 { Text("Übersprungene Einträge: \(page.skipped)").font(.caption) }
                ForEach(page.entries.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { entry in
                    NavigationLink {
                        let path = route + [entry.name]
                        if entry.directory {
                            DeviceFolderView(access: access, folder: folder, route: path)
                        } else {
                            DeviceFilePreview(access: access, folder: folder, route: path)
                        }
                    } label: { Label(entry.name, systemImage: entry.directory ? "folder" : "doc.text") }
                }
            } else { ProgressView("Ordner wird gelesen …") }
        }
        .navigationTitle(route.last ?? folder.root.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter, prompt: "Dateiname")
        .toolbar {
            Button("Aktualisieren", systemImage: "arrow.clockwise") { revision = UUID() }
                .disabled(access.folder?.id != folder.id)
        }
        .task(id: revision) {
            guard access.folder?.id == folder.id else { return }
            page = nil
            problem = ""
            let task = Task.detached(priority: .userInitiated) { [folder, route] in try folder.contents(route) }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
                guard !Task.isCancelled, access.folder?.id == folder.id else { return }
                page = result
            } catch {
                if !Task.isCancelled { problem = "Ordner nicht verfügbar. Prüfe die Freigabe und versuche es erneut." }
            }
        }
    }
}

private struct DeviceFilePreview: View {
    @ObservedObject var access: DeviceAccess
    let folder: DeviceFolder
    let route: [String]

    var body: some View {
        if access.folder?.id == folder.id {
            DocumentImporterView(folder: folder, path: route)
        } else {
            Text("Die Ordnerfreigabe wurde beendet.")
        }
    }
}
