import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct ContentView: View {
    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var useDualPaneLayout: Bool {
        horizontalSizeClass == .regular || engine.displayMetrics.isWideCanvas
    }

    private static func measureDisplay(_ proxy: GeometryProxy) -> FoldDisplayMetrics {
        let w = proxy.size.width.rounded()
        let h = proxy.size.height.rounded()
        let divRect: CGRect = .zero
        let occCount = 0

        return FoldDisplayMetrics(width: w, height: h, divisionRect: divRect, occlusionCount: occCount)
    }

    var body: some View {
        Group {
            if useDualPaneLayout {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    DuoSidebarView()
                        .navigationSplitViewColumnWidth(
                            min: 240,
                            ideal: engine.displayMetrics.idealSidebarWidth,
                            max: 380
                        )
                } detail: {
                    switch engine.selectedTab {
                    case 0:
                        SettingsHub()
                    case 1:
                        ModelsView()
                    default:
                        ChatView(isDualPane: true)
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                TabView(selection: $engine.selectedTab) {
                    ChatView(isDualPane: false)
                        .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right") }
                        .tag(2)
                    ModelsView()
                        .tabItem { Label("Modelle", systemImage: "externaldrive") }
                        .tag(1)
                    SettingsHub()
                        .tabItem { Label("Einstellungen", systemImage: "gearshape") }
                        .tag(0)

                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                HistoryNotice()
                DownloadStrip()
            }
        }
        .tint(Color.foldAccent)
        .onGeometryChange(for: FoldDisplayMetrics.self) { proxy in
            Self.measureDisplay(proxy)
        } action: { newMetrics in
            if engine.displayMetrics != newMetrics {
                engine.displayMetrics = newMetrics
            }
        }
    }
}

private struct HistoryNotice: View {
    @EnvironmentObject var engine: EngineManager

    var body: some View {
        if engine.hasUnsavedChat {
            VStack(alignment: .leading, spacing: 5) {
                Label("Chat noch nicht gespeichert", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.bold())
                Text("Lass die App geöffnet und prüfe den freien Speicher. Der Chat bleibt bis zum Speichern offen.")
                    .font(.caption)
                Button("Erneut speichern") { _ = engine.persistActiveThread() }
                    .font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.regularMaterial)
        } else if let warning = engine.historyWarning {
            HStack {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                Spacer()
                Button("Schließen") { engine.historyWarning = nil }
            }
            .padding(12)
            .background(.regularMaterial)
        }
    }
}

private struct ChatAttachmentLabel: View {
    let title: String
    let document: AttachedDocument?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: "doc.text.fill")
                .font(.caption.bold())
                .foregroundStyle(Color.foldAccent)
            if let document {
                if document.wasTruncated {
                    Text("Der Text wurde beim Import gekürzt.").font(.caption2)
                }
                if !document.keepInHistory {
                    Text("Dokumenttext nur im offenen Chat verfügbar.").font(.caption2)
                }
            } else {
                Text("Nur der Dateiname ist vorhanden. Hänge das Dokument bei Bedarf erneut an.")
                    .font(.caption)
            }
        }
        .foregroundStyle(.secondary)
        .padding(8)
        .background(Color.foldAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct DocumentPreview: View {
    @EnvironmentObject var engine: EngineManager
    let document: AttachedDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(document.filename, systemImage: "doc.text.fill")
                    .font(.subheadline.bold()).lineLimit(1)
                Spacer()
                Button { engine.composerDocument = nil } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .accessibilityLabel("Anhang entfernen")
            }
            let pages = document.pageCount.map { "\($0) S. · " } ?? ""
            let hint = document.wasTruncated ? " · gekürzt" : ""
            Text("\(pages)ca. \(document.estimatedTokens) Tokens\(hint)")
                .font(.caption2).foregroundStyle(.secondary)
            Toggle("Dokumenttext im Chat speichern", isOn: Binding(
                get: { document.keepInHistory },
                set: { engine.composerDocument?.keepInHistory = $0 }
            ))
            .font(.subheadline)
            Text(document.keepInHistory
                 ? "Der Text wird mit dem Chat unter „Dateien“ gespeichert. Die Originaldatei wird nicht kopiert."
                 : "Ohne Textkopie bleiben Dateiname, Antworten und Zusammenfassungen im Verlauf.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

struct DuoSidebarView: View {
    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager
    @State private var searchText = ""

    private var filteredThreads: [ChatThread] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return engine.threads }
        return engine.threads.filter { thread in
            if thread.title.lowercased().contains(q) { return true }
            return thread.messages.contains { $0.content.lowercased().contains(q) }
        }
    }

    private var contextFillFraction: Double {
        guard engine.currentContextCapacity > 0 else { return 0 }
        return min(1.0, Double(engine.currentContextPos) / Double(engine.currentContextCapacity))
    }

    var body: some View {
        List {
            Section("TensorFold") {
                sidebarNavRow(
                    title: "Chat",
                    icon: "bubble.left.and.bubble.right",
                    badge: engine.isGenerating ? "Live" : (engine.canChat ? "Bereit" : nil),
                    tag: 2
                )
                sidebarNavRow(
                    title: "Modelle",
                    icon: "externaldrive",
                    badge: engine.localModels.isEmpty ? nil : "\(engine.localModels.count)",
                    tag: 1
                )
                sidebarNavRow(
                    title: "Einstellungen",
                    icon: "gearshape",
                    badge: nil,
                    tag: 0
                )
            }

            Section("Aktives Modell") {
                if engine.canChat {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(engine.isGenerating ? Color.orange : Color.green)
                                .frame(width: 8, height: 8)
                            Text(engine.chatModelLabel)
                                .font(.caption.bold())
                                .lineLimit(2)
                        }
                        if !engine.isRemoteMode, engine.currentContextCapacity > 0 {
                            VStack(alignment: .leading, spacing: 2) {
                                ProgressView(value: contextFillFraction)
                                    .tint(contextFillFraction >= 0.85 ? Color.red : (contextFillFraction >= 0.65 ? Color.orange : Color.foldAccent))
                                Text("KV \(engine.currentContextPos) / \(engine.currentContextCapacity) tok\(engine.modelHasVision ? " - Vision" : "")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                } else {
                    Button {
                        engine.selectedTab = 1
                    } label: {
                        Label("Modell auswählen", systemImage: "square.and.arrow.down")
                            .font(.subheadline)
                    }
                }
            }

            Section("Unterhaltungen") {
                if filteredThreads.isEmpty {
                    Text(searchText.isEmpty ? "Deine Chats erscheinen hier." : "Keine passenden Chats.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredThreads) { thread in
                        let isActive = thread.id == engine.activeThreadId && engine.selectedTab == 2
                        Button {
                            voice.stopSpeaking()
                            engine.selectThread(thread)
                            engine.selectedTab = 2
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(thread.title)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(isActive ? Color.foldAccent : Color.primary)
                                            .lineLimit(1)
                                        if isActive {
                                            Text("Aktiv")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.foldAccent.opacity(0.15))
                                                .foregroundStyle(Color.foldAccent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Text("\(thread.messages.count) Nachrichten")
                                        Text(thread.updatedAt, style: .relative)
                                        if !thread.compactedSummary.isEmpty {
                                            Text("Zusammengefasst")
                                                .foregroundStyle(.purple)
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(engine.isGenerating)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                engine.deleteThread(thread)
                            } label: {
                                Label("In den Papierkorb", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $searchText, prompt: "Chats durchsuchen")
        .navigationTitle("TensorFold")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    voice.stopSpeaking()
                    engine.startNewChat(saveCurrent: true)
                    engine.selectedTab = 2
                } label: {
                    Label("Neuer Chat", systemImage: "square.and.pencil")
                }
                .disabled(engine.isGenerating)
            }
        }
    }

    @ViewBuilder
    private func sidebarNavRow(title: String, icon: String, badge: String?, tag: Int) -> some View {
        let isSelected = engine.selectedTab == tag
        Button {
            dismissKeyboard()
            engine.selectedTab = tag
        } label: {
            HStack {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.foldAccent : Color.primary)
                Spacer()
                if let badge = badge {
                    Text(badge)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(isSelected ? Color.foldAccent.opacity(0.16) : Color.secondary.opacity(0.14))
                        .foregroundStyle(isSelected ? Color.foldAccent : Color.secondary)
                        .clipShape(Capsule())
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ProbeView: View {
    @EnvironmentObject var engine: EngineManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private func sizeClassName(_ sc: UserInterfaceSizeClass?) -> String {
        switch sc {
        case .regular: return "Regulär"
        case .compact: return "Kompakt"
        default: return "Unbekannt"
        }
    }

    var body: some View {
        Group {
            List {
                FoldBanner(title: "Systemcheck", detail: "GPU, Speicher und Lesetempo testen", symbol: "waveform.path.ecg")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                Section("Status") {
                    HStack {
                        if engine.probeRunning { ProgressView().padding(.trailing, 6) }
                        Text(engine.probeStatus).font(.subheadline)
                    }
                    Button("Systemcheck starten") {
                        engine.runFullAutoProbe()
                    }
                    .disabled(engine.probeRunning)
                    Text("Der Test läuft nur auf Wunsch. Danach siehst du die Messwerte für dieses Gerät.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Darstellung") {
                    let dm = engine.displayMetrics
                    LabeledContent("Bildschirmmodus", value: dm.postureDescription)
                    LabeledContent("Ansicht", value: (horizontalSizeClass == .regular || dm.isWideCanvas) ? "Zwei Spalten" : "Tabs")
                    LabeledContent("Fenstergröße", value: "\(Int(dm.width)) x \(Int(dm.height)) pt")
                    LabeledContent("Größenklassen (B / H)", value: "\(sizeClassName(horizontalSizeClass)) / \(sizeClassName(verticalSizeClass))")
                    if dm.divisionRect != .zero {
                        let r = dm.divisionRect
                        LabeledContent("Trennbereich", value: "x:\(Int(r.minX)) y:\(Int(r.minY)) (\(Int(r.width))x\(Int(r.height)) pt)")
                    } else {
                        LabeledContent("Trennbereich", value: "Keiner")
                    }
                    LabeledContent("Verdeckte Bereiche", value: "\(dm.occlusionCount)")
                }

                if let p = engine.probe {
                    Section("Apple Silicon GPU & Metal 4") {
                        LabeledContent("Gerät", value: p.deviceName)
                        LabeledContent("Architektur", value: "\(p.archName) (gen \(p.gpuGeneration))")
                        LabeledContent("iOS-Version", value: p.osVersion)
                        LabeledContent("Metal-4-Warteschlange", value: p.hasMetal4 ? "Ja" : "Nein")
                        LabeledContent("Metal-4-Tensoreinheiten", value: p.hasTensorUnits ? "Ja" : "Nein")
                        LabeledContent("Kompilierte Shader", value: "\(p.shadersPassed)/\(p.shadersTotal) (\(String(format: "%.0f ms", p.shaderCompileMs)))")
                    }

                    Section("Arbeitsspeicher beim Test") {
                        LabeledContent("Physischer Speicher", value: String(format: "%.2f GiB", p.physicalMemoryGiB))
                        LabeledContent("Für die App verfügbar", value: String(format: "%.2f GiB", p.procAvailableMemoryGiB))
                        LabeledContent("Empfehlung für Metal", value: String(format: "%.2f GiB", p.recommendedMaxWorkingSetGiB))
                        LabeledContent("Max. Metal-Puffer", value: String(format: "%.2f GiB", p.maxBufferLengthGiB))
                        LabeledContent("App-Verbrauch", value: String(format: "%.3f GiB", p.physFootprintGiB))
                    }

                    Section("Bericht der Shader-Kompilierung") {
                        Text(p.shaderReport)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                if let r = engine.memoryRamp {
                    Section("Metal-Speichertest") {
                        LabeledContent("Maximum (128-MiB-Schritte)", value: "\(r.allocatedMB) MiB (\(String(format: "%.2f GiB", Double(r.allocatedMB) / 1024.0)))")
                        LabeledContent("Spitze bei Metal", value: String(format: "%.2f GiB", r.metalAllocatedAtPeakGiB))
                        LabeledContent("Spitze der App", value: String(format: "%.2f GiB", r.physFootprintAtPeakGiB))
                        LabeledContent("Frei davor / bei Last / danach", value: String(format: "%.2f -> %.2f -> %.2f GiB", r.procAvailableBeforeGiB, r.procAvailableAtPeakGiB, r.procAvailableAfterGiB))
                        LabeledContent("Abschluss", value: r.stoppedByHeadroom ? "Speicherreserve erreicht" : (r.stoppedByAllocFail ? "Zuweisung fehlgeschlagen" : "Ziel erreicht"))
                    }
                }

                if let n = engine.nvmeBench {
                    Section("NVMe-Lesegeschwindigkeit ohne Cache") {
                        LabeledContent("4 KB zufällig (PLE)", value: String(format: "%.1f us (%.0f IOPS)", n.ple4kbAvgUs, n.ple4kbIops))
                        LabeledContent("768 KB zufällig (Experten)", value: String(format: "%.2f ms (%.0f MB/s)", n.expert768kbAvgMs, n.expert768kbMBs))
                    }
                }
            }
            .navigationTitle("Diagnose").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ModelFolderControls: View {
    @EnvironmentObject var engine: EngineManager
    @State private var choosing = false
    @State private var choosingGGUF = false
    @AppStorage("tf.ggufCPU") private var cpuOnly = false

    var body: some View {
        Group {
            if let warning = engine.modelFolderWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if engine.localModels.isEmpty {
                Text("Schon ein Modell installiert? Öffne in „Dateien“ den Modellordner mit config.json. Bei einer separaten Test-App ist dafür einmal eine Freigabe nötig.")
                    .font(.subheadline)
            }
            Button { choosing = true } label: {
                Label("Vorhandenen Modellordner verknüpfen", systemImage: "folder.badge.plus")
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): engine.linkModelFolder(url)
                case .failure(let error): engine.lastError = error.localizedDescription
                }
            }
            Button { choosingGGUF = true } label: {
                Label("GGUF-Datei verknüpfen", systemImage: "doc.badge.plus")
            }
            .fileImporter(isPresented: $choosingGGUF, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url):
                    guard url.pathExtension.lowercased() == "gguf" else {
                        engine.lastError = "Wähle eine einzelne GGUF-Datei."
                        return
                    }
                    engine.linkModelFolder(url)
                case .failure(let error): engine.lastError = error.localizedDescription
                }
            }
            Toggle("GGUF beim Laden nur mit CPU nutzen", isOn: $cpuOnly)
            Text("Nutze eine vollständig heruntergeladene GGUF-Textdatei aus vertrauenswürdiger Quelle. Beginne mit einem kleinen Modell. Eine neue Verknüpfung ersetzt die bisherige. Weitere GGUF-Dateien kannst du im Ordner Models ablegen.")
                .font(.caption).foregroundStyle(.secondary)
            if engine.hasLinkedFolder {
                Button("Verknüpfung lösen", role: .destructive) { engine.unlinkModelFolder() }
                Text("Die Dateien bleiben am ursprünglichen Speicherort.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(engine.isGenerating || engine.isDownloading || engine.isLoadingModel)
    }
}

struct ModelsView: View {
    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager
    @FocusState private var isFieldFocused: Bool
    @State private var advanced = false
    @State private var lan = false
    @State private var modelForDeletion: LocalModelInfo?
    private var installed: Bool { engine.localModels.contains { $0.name == selectedHfShortName } }

    private var modelStatus: String {
        if engine.scanningModels { return "Modelle werden gesucht" }
        if engine.isLoadingModel { return "Modell wird geladen" }
        if engine.loadedModelName != nil { return "Modell aktiv" }
        return engine.localModels.isEmpty ? "Kein Modell in dieser App gefunden" : "Lokale Modelle"
    }

    private var modelDetail: String {
        if let name = engine.loadedModelName { return name }
        if engine.scanningModels { return "Lokale Modellordner werden geprüft." }
        if engine.isLoadingModel { return engine.loadDetail }
        if engine.localModels.isEmpty { return "Vorhandenen Ordner verknüpfen oder Modell hinzufügen." }
        return "Deine Modelle sind bereits auf diesem Gerät."
    }

    private var selectedHfShortName: String {
        engine.hfRepoId
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/")
            .last
            .map(String.init) ?? "Modellpaket"
    }

    var body: some View {
        NavigationStack {
            List {
                if let err = engine.lastError {
                    Section("Hinweis") {
                        Text(err).foregroundStyle(.red).font(.caption)
                    }
                }

                FoldBanner(title: modelStatus, detail: modelDetail,
                           symbol: engine.loadedModelName == nil ? "square.stack.3d.up.fill" : "checkmark.circle.fill")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                Section("Auf diesem Gerät") {
                    if engine.isLoadingModel {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(engine.loadProgress))
                            Text("\(engine.loadStage): \(engine.loadDetail)").font(.caption)
                        }
                    }
                    if !engine.localModels.isEmpty {
                        ForEach(engine.localModels) { m in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.name).font(.headline).fixedSize(horizontal: false, vertical: true)

                                    Text(String(format: "%.2f GiB (%d Dateien)%@", Double(m.totalBytes) / (1024*1024*1024), m.fileCount, m.isGGUF ? " · GGUF" : (m.hasVisionShard ? " · Vision" : "")))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if engine.loadedModelName == m.name {
                                    Button("Entladen") { engine.unloadModel() }.buttonStyle(.bordered).disabled(engine.isGenerating)
                                } else {
                                    Button("Laden") { engine.loadModel(m) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                                        .disabled(engine.isLoadingModel || engine.isGenerating)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !engine.isLinkedModel(m) {
                                    Button(role: .destructive) {
                                        modelForDeletion = m
                                    } label: {
                                        Label("Löschen", systemImage: "trash")
                                    }
                                    .disabled(engine.isLoadingModel || engine.isGenerating || engine.isDownloading)
                                }
                            }
                        }
                    }
                    if !engine.scanningModels { ModelFolderControls() }
                    Button("Erneut nach Modellen suchen") { engine.refreshLocalModels() }
                        .disabled(engine.scanningModels || engine.isLoadingModel || engine.isGenerating || engine.isDownloading)
                    Toggle("Modell automatisch laden", isOn: $engine.autoLoadLastModel)
                        .onChange(of: engine.autoLoadLastModel) { _, enabled in
                            if enabled { engine.refreshLocalModels() }
                        }
                }
                Section { DisclosureGroup("Modell konfigurieren", isExpanded: $advanced) {
                    Picker("Kontextlänge", selection: $engine.contextLength) {
                        Text("2.048").tag(UInt32(2048))
                        Text("4.096").tag(UInt32(4096))
                        Text("8.192").tag(UInt32(8192))
                        Text("16.384").tag(UInt32(16384))
                        Text("32.768").tag(UInt32(32768))
                    }
                    OutputLengthPicker()
                    Picker("GPU-Cache", selection: $engine.expertCacheMB) {
                        Text("Automatisch nach freiem Speicher").tag(UInt32(0))
                        Text("256 MiB (minimal)").tag(UInt32(256))
                        Text("384 MiB").tag(UInt32(384))
                        Text("512 MiB").tag(UInt32(512))
                        Text("768 MiB").tag(UInt32(768))
                        Text("1.024 MiB").tag(UInt32(1024))
                        Text("1.536 MiB").tag(UInt32(1536))
                        Text("2.048 MiB").tag(UInt32(2048))
                        Text("3.072 MiB").tag(UInt32(3072))
                        Text("4.096 MiB").tag(UInt32(4096))
                        Text("6.144 MiB").tag(UInt32(6144))
                        Text("8.192 MiB").tag(UInt32(8192))
                        Text("10.240 MiB").tag(UInt32(10240))
                    }
                    Picker("Bilddetails", selection: $engine.visionMaxTokens) {
                        Text("64 Tokens · schnell").tag(UInt32(64))
                        Text("128 Tokens · Standard").tag(UInt32(128))
                        Text("192 Tokens · ausgewogen").tag(UInt32(192))
                        Text("256 Tokens · detailreich").tag(UInt32(256))
                    }
                    Toggle("Kontext bei 85 % kürzen", isOn: $engine.autoCompactEnabled)
                    Toggle("Q8-Dekodierung", isOn: $engine.useQ8Backbone)
                    if engine.loadedModelName != nil {
                        Button("Einstellungen übernehmen und neu laden") {
                            engine.reloadCurrentModel()
                        }
                        .disabled(engine.isGenerating || engine.isLoadingModel)
                    }
                }

                }
                Section { DisclosureGroup("Werkzeuge & Sprache") {
                    Toggle("Lokale Werkzeuge", isOn: $engine.toolsEnabled)
                    Text("Websuche und direkte HTTPS-Links aktivierst du im Chat. Nach einer Websuche bleiben lokale Werkzeuge in diesem Verlauf zum Schutz vor fremden Anweisungen gesperrt.").font(.caption).foregroundStyle(.secondary)
                    NavigationLink("Sprache und Diktat") { VoicePreferencesView() }
                }
                }
                Section("Modelle von Hugging Face") {

                    ForEach(engine.hfPresets) { preset in
                        let isSelected = engine.hfRepoId.trimmingCharacters(in: .whitespacesAndNewlines) == preset.repo
                        Button {
                            engine.hfRepoId = preset.repo
                            isFieldFocused = false
                            dismissKeyboard()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? Color.foldAccent : Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.title)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.primary)
                                    Text(preset.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isSelected {
                                    Text("Auswahl")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.foldAccent.opacity(0.15))
                                        .foregroundStyle(Color.foldAccent)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(engine.isDownloading)
                    }
                    TextField("Anbieter/Modell", text: $engine.hfRepoId, axis: .vertical)
                        .lineLimit(1...2)
                        .font(.system(.caption, design: .monospaced))
                        .focused($isFieldFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            isFieldFocused = false
                            dismissKeyboard()
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(engine.isDownloading)

                    if engine.downloadTelemetry.source == "hf" && engine.downloadTelemetry.phase != "idle" &&
                        (engine.isDownloading || engine.downloadTelemetry.model == selectedHfShortName) {
                        DownloadPanel()
                    }
                    if !(engine.isDownloading && engine.downloadTelemetry.source == "hf") {
                        Button {
                            isFieldFocused = false
                            dismissKeyboard()
                            engine.downloadPackFromHuggingFace()
                        } label: {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill")
                                Text(huggingFaceAction)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(engine.isDownloading || engine.isFetchingLanPacks || engine.hfRepoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                }

                Section { DisclosureGroup("Über WLAN vom Computer laden", isExpanded: $lan) {
                    TextField("http://<Computer-IP>:8765", text: $engine.downloadURLText)
                        .focused($isFieldFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            isFieldFocused = false
                            dismissKeyboard()
                            engine.fetchLanPacks()
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(engine.isDownloading || engine.isFetchingLanPacks)
                    Button {
                        isFieldFocused = false
                        dismissKeyboard()
                        engine.fetchLanPacks()
                    } label: {
                        HStack {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text(engine.isFetchingLanPacks ? "Suche im Netzwerk …" : "Modelle im Netzwerk suchen")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(engine.isDownloading || engine.isFetchingLanPacks || engine.downloadURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if engine.downloadTelemetry.phase == "idle" && !engine.downloadStatus.isEmpty {
                        Text(engine.downloadStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    if engine.downloadTelemetry.source == "lan" && engine.downloadTelemetry.phase != "idle" &&
                        !engine.lanPacks.contains(where: { $0.name == engine.downloadTelemetry.model }) {
                        DownloadPanel()
                    }

                    if !engine.lanPacks.isEmpty {
                        ForEach(engine.lanPacks) { pack in
                            let installed = engine.localModels.contains { $0.name == pack.name }
                            Button {
                                isFieldFocused = false
                                dismissKeyboard()
                                engine.downloadLanPack(pack)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: installed ? "arrow.clockwise.circle.fill" : "arrow.down.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(engine.isDownloading ? Color.secondary : Color.foldAccent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pack.name)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                        Text(String(format: "%.2f GiB - %@ (%d Dateien)%@", Double(pack.total_bytes) / (1024*1024*1024), pack.format, pack.file_count, pack.has_vision ? " - Vision" : ""))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(installed ? "Prüfen" : "Download")
                                        .font(.caption.bold())
                                        .foregroundStyle(engine.isDownloading ? Color.secondary : Color.foldAccent)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(engine.isDownloading || engine.isFetchingLanPacks)
                            if engine.downloadTelemetry.source == "lan" && engine.downloadTelemetry.model == pack.name &&
                                engine.downloadTelemetry.phase != "idle" {
                                DownloadPanel()
                            }
                        }
                    } else {
                        Button("Standardmodell aus dem Netzwerk laden") {
                            isFieldFocused = false
                            dismissKeyboard()
                            engine.downloadPackFromLAN()
                        }
                        .disabled(engine.isDownloading || engine.isFetchingLanPacks || engine.downloadURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isFieldFocused {
                        Button("Fertig") {
                            isFieldFocused = false
                            dismissKeyboard()
                        }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        isFieldFocused = false
                        dismissKeyboard()
                    } label: {
                        Label("Tastatur ausblenden", systemImage: "keyboard.chevron.compact.down")
                    }
                }
            }
            .navigationTitle("Modelle").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if engine.downloadTelemetry.source == "lan" && engine.downloadTelemetry.phase != "idle" { lan = true }
            }
            .confirmationDialog("Modell vom Gerät löschen?", isPresented: Binding(
                get: { modelForDeletion != nil },
                set: { if !$0 { modelForDeletion = nil } }
            ), titleVisibility: .visible, presenting: modelForDeletion) { model in
                Button("Modell löschen", role: .destructive) { engine.deleteLocalModel(model) }
                Button("Abbrechen", role: .cancel) {}
            } message: { model in
                Text("„\(model.name)“ wird entfernt. Deine Chats bleiben erhalten.")
            }
        }
    }

    private var huggingFaceAction: String {
        let last = engine.downloadTelemetry
        if last.source == "hf", last.model == selectedHfShortName {
            if last.phase == "paused" { return "Download fortsetzen" }
            if last.phase == "failed" { return "Erneut versuchen" }
        }
        return installed ? "Download prüfen oder fortsetzen" : "Modell herunterladen"
    }
}

private struct OutputLengthPicker: View {
    @EnvironmentObject var engine: EngineManager
    private var choices: [UInt32] {
        Set<UInt32>([512, 1024, 2048, 4096, 8192, 16384, engine.maxNewTokens]).sorted()
    }

    var body: some View {
        Picker("Max. Antwortlänge", selection: $engine.maxNewTokens) {
            ForEach(choices, id: \.self) { value in Text("\(value) Tokens").tag(value) }
        }
    }
}

private struct ChatScrollMetrics: Equatable {
    let contentHeight: CGFloat
    let visibleHeight: CGFloat
    let distanceFromBottom: CGFloat
}

private enum ChatSheet: String, Identifiable {
    case history, queue, documents, speech, commands, knowledge, table, python, access, obsidian, quickWiki, live
    var id: String { rawValue }
}

struct ChatView: View {
    var isDualPane: Bool = false
    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var processingPhoto = false
    @State private var isPinnedToBottom = true
    @State private var isUserScrolling = false
    @State private var commandDraft = ""
    @State private var liveRequest = ""
    @AppStorage("tf.pendingLive") private var pendingLive = false
    @State private var originalID = UUID()
    @State private var proposal: String?
    @State private var tableSource = ""
    @State private var knowledgeQuery = ""
    @State private var pythonSource = ""
    @State private var pythonCommand: String?
    @AppStorage("tf.openTimers") private var openTimers = false
    @AppStorage("tf.openWiki") private var openWiki = false
    @State private var sheet: ChatSheet?
    @State private var notebookPage = "capture"
    @State private var notebookSeed = ""
    @State private var acceptances = 0
    @State private var confirmRemote = false
    @FocusState private var isDraftFocused: Bool
    @AppStorage("tf.showStats") private var showStats = false

    private var streamingScrollKey: Int {
        guard let last = engine.messages.last else { return 0 }
        return last.content.count + last.thinking.count + last.toolRecords.count * 1024 + last.statsLine.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                status
                transcript.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .modifier(ChatKeyboardLayout(focused: isDraftFocused, isDualPane: isDualPane, composer: composer))
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("TensorFold").navigationBarTitleDisplayMode(.inline)
            .toolbar { controls }
            .sheet(item: $sheet, onDismiss: resumeNotebookIntake) { selected in
                switch selected {
                case .history: ThreadLibraryView()
                case .python:
                    NavigationStack {
                        PythonConsoleView(code: pythonSource, originalCommand: pythonCommand).toolbar { closeSheet }
                    }
                case .quickWiki: NavigationStack { NotebookQuickCapture(page: notebookPage, seed: notebookSeed).toolbar { closeSheet } }
                case .obsidian: NavigationStack { ObsidianView().toolbar { closeSheet } }
                case .access: NavigationStack { DeviceAccessView().toolbar { closeSheet } }
                case .live: NavigationStack { PhoneLiveView(seed: liveRequest, access: engine.deviceAccess) }
                case .knowledge: NavigationStack { KnowledgeShelfView(initialQuery: knowledgeQuery) }
                case .table: NavigationStack { TableAnalysisView(text: tableSource).toolbar { closeSheet } }
                case .commands:
                    NavigationStack {
                        CommandCenterView(original: commandDraft, threadID: originalID, suggested: proposal)
                            .toolbar { closeSheet }
                    }
                case .queue: NavigationStack { TaskQueueView().toolbar { closeSheet } }
                case .documents: NavigationStack { DocumentImporterView().toolbar { closeSheet } }
                case .speech: NavigationStack { VoicePreferencesView().toolbar { closeSheet } }
                }
            }
            .fullScreenCover(isPresented: $showCamera, onDismiss: resumeIfNeeded) {
                CameraPicker { engine.composerImage = $0 }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: openWiki, initial: true) { _, _ in resumeNotebookIntake() }
            .onChange(of: pendingLive, initial: true) { _, _ in resumeNotebookIntake() }
            .onChange(of: engine.isTemporary) { _, _ in resumeNotebookIntake() }
            .onChange(of: openTimers, initial: true) { _, flag in
                if flag && engine.isUnlocked && !engine.isTemporary && sheet == nil {
                    openTimers = false
                    showCommands()
                }
            }
            .onChange(of: showPhotoPicker) { _, presented in
                if !presented && selectedPhotoItem == nil { resumeIfNeeded(); resumeNotebookIntake() }
            }
            .onChange(of: selectedPhotoItem) { _, value in
                if let value { importPhoto(value) }
            }
            .onChange(of: engine.activeThreadId) { _, _ in voice.stopListening() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { voice.stopListening() }
                if phase == .active { resumeNotebookIntake() }
            }
            .onDisappear { voice.stopListening() }
            .sensoryFeedback(.impact(weight: .light), trigger: acceptances)
            .alert("Dokument an den PC senden?", isPresented: $confirmRemote) {
                Button("Abbrechen", role: .cancel) {}
                Button("An PC senden") { submit(confirmed: true) }
            } message: {
                Text("Deine Nachricht und der aus „\(engine.composerDocument?.filename ?? "Dokument")“ gelesene Text werden an den eingerichteten PC übertragen.")
            }
        }
    }

    private func resumeNotebookIntake() {
        guard engine.isUnlocked, !engine.isTemporary, sheet == nil, !showCamera, !showPhotoPicker,
              scenePhase == .active else { return }
        if pendingLive {
            isDraftFocused = false
            liveRequest = ""
            sheet = .live
            return
        }
        notebookSeed = ""
        guard openWiki || PendingNotebookShares.hasMore else { return }
        let item = PendingNotebookShares.take()
        openWiki = PendingNotebookShares.hasMore
        notebookPage = item == nil ? "capture" : "shared"
        notebookSeed = item ?? ""
        isDraftFocused = false
        sheet = .quickWiki
    }

    private var closeSheet: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Schließen") { sheet = nil }
        }
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { sheet = .history } label: {
                Label("Chats und Projekte", systemImage: "books.vertical")
            }.disabled(engine.isGenerating || processingPhoto)
        }
        ToolbarItem(placement: .principal) {
            Button {
                isDraftFocused = false
                engine.selectedTab = engine.isRemoteMode ? 0 : 1
            } label: {
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text(engine.isTemporary ? "Temporärer Chat" : (engine.activeProject ?? "TensorFold")).font(.headline)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }
                    Text(engine.canChat ? engine.chatModelLabel : (engine.isRemoteMode ? "PC einrichten" : engine.isLoadingModel ? "Modell wird geladen" : "Modell auswählen"))
                        .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }.lineLimit(1).frame(maxWidth: 200)
            }.buttonStyle(.plain)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                voice.stopListening()
                voice.stopSpeaking()
                engine.startNewChat(saveCurrent: true)
            } label: {
                Label("Neuer Chat", systemImage: "square.and.pencil")
            }.disabled(engine.isGenerating || processingPhoto)
            moreMenu
        }
    }

    private var moreMenu: some View {
        Menu {
            Button {
                voice.stopListening()
                voice.stopSpeaking()
                engine.startNewChat(temporary: !engine.isTemporary)
            } label: {
                Label(engine.isTemporary ? "Temporären Chat beenden" : "Neuer temporärer Chat", systemImage: "eye.slash")
            }.disabled(engine.isGenerating || processingPhoto || (!engine.isTemporary && engine.loadedModelName == nil))
            if !engine.isTemporary {
                Button { showCommands() } label: { Label("Kurzbefehle und Erinnerungen", systemImage: "command") }
                Button { knowledgeQuery = ""; sheet = .knowledge } label: { Label("Wissensablage", systemImage: "books.vertical") }
            }
            Button {
                tableSource = ChatCommand.parse(engine.composerDraft)?.argument ?? engine.composerDraft
                sheet = .table
            } label: { Label("Tabelle und Diagramm", systemImage: "chart.bar.xaxis") }
            Button { sheet = .queue } label: {
                Label("Aufgaben (\(engine.pendingCount))", systemImage: "list.bullet.rectangle")
            }
            Button { openPython() } label: { Label("Python-Konsole", systemImage: "chevron.left.forwardslash.chevron.right") }
            if !engine.isTemporary {
                Button { endEditing(); sheet = .obsidian } label: { Label("Obsidian", systemImage: "diamond") }
                Button { endEditing(); notebookPage = "capture"; notebookSeed = ""; sheet = .quickWiki } label: { Label("Schnellerfassung", systemImage: "square.and.pencil") }
                Button {
                    endEditing()
                    liveRequest = ChatCommand.parse(engine.composerDraft)?.argument ?? engine.composerDraft
                    sheet = .live
                } label: { Label("iPhone Live", systemImage: "hand.tap") }
                Button { endEditing(); sheet = .access } label: { Label("Gerätezugriff", systemImage: "iphone") }
            }
            Button { sheet = .speech } label: { Label("Sprache und Diktat", systemImage: "waveform") }
            Toggle("Antworten vorlesen", isOn: $voice.autoSpeakEnabled)
            if !engine.isRemoteMode {
                Divider()
                OutputLengthPicker()
                if !engine.isTemporary && !engine.usingGGUF { Toggle("Lokale Werkzeuge", isOn: $engine.toolsEnabled) }
                Toggle("Leistungsdaten anzeigen", isOn: $showStats)
                Toggle("Kontext automatisch kürzen", isOn: $engine.autoCompactEnabled)
                Button { engine.compactHistoryNow() } label: {
                    Label("Verlauf zusammenfassen", systemImage: "arrow.triangle.2.circlepath")
                }.disabled(engine.usingGGUF || engine.isGenerating || !engine.canChat || engine.messages.count < 4)
            }
            if !engine.messages.isEmpty && !engine.isGenerating {
                Divider()
                ShareLink(item: engine.currentThreadMarkdown()) {
                    Label("Als Markdown exportieren", systemImage: "square.and.arrow.up")
                }
            }
        } label: { Label("Chatoptionen", systemImage: "ellipsis.circle") }
    }

    @ViewBuilder private var status: some View {
        if engine.isTemporary {
            Label("Nur lokal · Kein Verlauf, Gedächtnis, Web oder Warteschlange. Beim Chatwechsel wird der Inhalt verworfen.", systemImage: "eye.slash")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
        }
        if engine.isRemoteMode && !engine.canChat {
            Button("PC-Verbindung einrichten") { engine.selectedTab = 0 }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).padding(.vertical, 8)
        } else if !engine.isRemoteMode {
            if engine.scanningModels && engine.loadedModelName == nil {
                ProgressView("Modelle werden gesucht …").font(.subheadline).padding(10)
            } else if engine.isLoadingModel {
                ProgressView(value: Double(engine.loadProgress)) {
                    Text("Lade Modell · \(engine.loadDetail)").lineLimit(1)
                }.font(.caption).padding(.horizontal)
            } else if !engine.canChat {
                Button { engine.selectedTab = 1 } label: {
                    Label(engine.localModels.isEmpty ? "Modell verknüpfen oder laden" : "Modell aktivieren",
                          systemImage: "square.stack.3d.up")
                        .font(.subheadline.weight(.semibold))
                }.buttonStyle(.bordered).buttonBorderShape(.capsule).padding(.vertical, 8)
            }
            if showStats && !isDraftFocused && !engine.liveHud.isEmpty {
                VStack(spacing: 3) {
                    Text(engine.liveHud).font(.system(.caption2, design: .monospaced))
                    if engine.currentContextCapacity > 0 {
                        let amount = min(1.0, Double(engine.currentContextPos) / Double(engine.currentContextCapacity))
                        ProgressView(value: amount).tint(amount >= 0.85 ? Color.orange : Color.foldAccent)
                    }
                }.padding(.horizontal)
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if engine.messages.isEmpty {
                        FoldStart(editing: isDraftFocused) { prompt in
                            guard !voice.isListening, !voice.isStarting,
                                  let text = ChatStarter.insert(prompt, into: engine.composerDraft,
                                                                hasMessages: !engine.messages.isEmpty)
                            else { return }
                            engine.composerDraft = text
                            isDraftFocused = true
                        }.disabled(voice.isListening || voice.isStarting)
                    }
                    ForEach(engine.messages) { msg in ChatMessageRow(msg: msg).id(msg.id) }
                    Color.clear.frame(height: 1).id("chat-bottom")
                }
                .padding()
                .frame(maxWidth: isDualPane ? 800 : .infinity, alignment: .topLeading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onScrollPhaseChange { _, newPhase in
                isUserScrolling = (newPhase == .interacting || newPhase == .decelerating)
            }
            .onScrollGeometryChange(for: ChatScrollMetrics.self) { geo in
                let distance = max(0, geo.contentSize.height - geo.visibleRect.maxY)
                return ChatScrollMetrics(
                    contentHeight: geo.contentSize.height.rounded(),
                    visibleHeight: geo.visibleRect.height.rounded(),
                    distanceFromBottom: distance.rounded()
                )
            } action: { oldValue, newValue in
                if isUserScrolling {
                    if newValue.distanceFromBottom > 32 {
                        isPinnedToBottom = false
                    } else if newValue.distanceFromBottom <= 24 {
                        isPinnedToBottom = true
                    }
                    return
                }
                if !engine.messages.isEmpty && isPinnedToBottom && (newValue.contentHeight > oldValue.contentHeight || newValue.visibleHeight < oldValue.visibleHeight) {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: engine.messages.count) { _, _ in
                isPinnedToBottom = true
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
            .onChange(of: engine.activeThreadId) { _, _ in
                isPinnedToBottom = true
                proxy.scrollTo("chat-bottom", anchor: .bottom)
            }
            .onChange(of: streamingScrollKey) { _, _ in
                if isPinnedToBottom && !isUserScrolling {
                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !isPinnedToBottom && !engine.messages.isEmpty {
                    Button {
                        isPinnedToBottom = true
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("chat-bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.foldAccent)
                            .shadow(radius: 3)
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                    .accessibilityLabel("Zum Ende springen")
                }
            }
        }

    }

    private var hasMedia: Bool { engine.composerDocument != nil || engine.composerImage != nil }
    private var hasText: Bool { !engine.composerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSubmit: Bool {
        guard !processingPhoto, !voice.isStarting, !voice.isListening else { return false }
        if ChatCommand.parse(engine.composerDraft) != nil { return true }
        if engine.isGenerating { return !engine.isTemporary && hasText && !hasMedia }
        if engine.composerImage != nil && (engine.isRemoteMode || !engine.modelHasVision) { return false }
        return engine.canChat && (hasText || hasMedia)
    }

    private func endEditing() {
        isDraftFocused = false
        dismissKeyboard()
    }

    private var composer: some View {
        VStack(spacing: 6) {
            activity
            if !engine.isTemporary && !voice.isListening {
                if let cmd = ChatCommand.parse(engine.composerDraft) {
                    Button { handle(cmd) } label: {
                        Label("Kurzbefehl \(cmd.name) öffnen", systemImage: "command").font(.caption.bold())
                    }
                } else if let idea = ChatCommand.suggestion(for: engine.composerDraft),
                          !engine.preferences.notes.contains(where: { $0.text.caseInsensitiveCompare(idea) == .orderedSame }) {
                    Button { showCommands(suggested: idea) } label: {
                        Label("Als persönliche Notiz merken?", systemImage: "bookmark").font(.caption.bold())
                    }
                }
            }
            if isDraftFocused && hasMedia {
                Button(action: endEditing) {
                    Label(engine.composerDocument?.filename ?? "Foto angehängt", systemImage: "paperclip")
                        .lineLimit(1).truncationMode(.middle).font(.caption.bold())
                }
                .accessibilityHint("Tastatur schließen und Anhang anzeigen")
            } else {
                if let img = engine.composerImage { photoPreview(img) }
                if let doc = engine.composerDocument { DocumentPreview(document: doc) }
            }
            ChatInputPanel(
                placeholder: engine.isGenerating ? "Weitere Aufgabe …" : "Nachricht schreiben …",
                text: $engine.composerDraft,
                focus: $isDraftFocused,
                disabled: voice.isListening || voice.isStarting,
                onCommandReturn: {
                    guard canSubmit else { return false }
                    submit()
                    return true
                },
                controls: composerControls
            )
        }.frame(maxWidth: 820)
    }

    private var composerControls: some View {
        HStack(spacing: 4) {
            attachmentMenu
            if !engine.isTemporary {
                SearchControls(access: engine.deviceAccess, compact: isDraftFocused,
                               python: { openPython() }, device: { endEditing(); sheet = .access },
                               obsidian: { endEditing(); sheet = .obsidian })
            }
            if !engine.usingGGUF && !engine.isRemoteMode && !engine.isGenerating {
                Button { engine.enableThinking.toggle() } label: {
                    Image(systemName: "brain.head.profile").frame(width: 38, height: 40)
                        .foregroundStyle(engine.enableThinking ? Color.foldAccent : Color.secondary)
                        .background(Color.foldAccent.opacity(engine.enableThinking ? 0.12 : 0), in: Circle())
                }
                .accessibilityLabel("Denkmodus").accessibilityValue(engine.enableThinking ? "An" : "Aus")
            }
            Spacer(minLength: 0)
            if isDraftFocused {
                Button(action: endEditing) {
                    Image(systemName: "keyboard.chevron.compact.down").frame(width: 40, height: 40)
                }
                .accessibilityLabel("Tastatur ausblenden")
                .accessibilityIdentifier("chat.dismissKeyboard")
            }
            if engine.isGenerating {
                Button {
                    engine.cancelGeneration()
                    voice.stopSpeaking()
                } label: {
                    Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(.red)
                        .frame(width: 38, height: 40)
                }.accessibilityLabel("Aktuelle Antwort stoppen")
            } else {
                mic
            }
            Button { submit() } label: {
                Image(systemName: engine.isGenerating ? "text.badge.plus" : "arrow.up")
                    .font(.body.bold()).foregroundStyle(Color(uiColor: .systemBackground))
                    .frame(width: 40, height: 40)
                    .background(canSubmit ? Color.foldAccent : Color.secondary.opacity(0.35), in: Circle())
            }
            .disabled(!canSubmit)
            .accessibilityLabel(engine.isGenerating ? "Zur Warteschlange hinzufügen" : "Nachricht senden")
            .accessibilityIdentifier("chat.send")
        }
    }

    @ViewBuilder private var activity: some View {
        if let message = voice.voiceError ?? engine.lastError {
            HStack {
                Text(message).font(.caption).foregroundStyle(.red).lineLimit(4)
                Spacer()
                Button {
                    if voice.voiceError != nil { voice.voiceError = nil } else { engine.lastError = nil }
                } label: { Image(systemName: "xmark.circle") }.accessibilityLabel("Hinweis schließen")
            }.padding(.horizontal)
        }
        if processingPhoto || !engine.statusBanner.isEmpty {
            HStack {
                ProgressView().controlSize(.small)
                Text(processingPhoto ? "Foto wird verarbeitet …" : engine.statusBanner).lineLimit(2)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal)
        }
        if engine.isGenerating || engine.pendingCount > 0 || voice.isSpeaking {
            HStack {
                if engine.isGenerating || engine.pendingCount > 0 {
                    Button { sheet = .queue } label: {
                        Label("\(engine.pendingCount) wartend", systemImage: "list.bullet.rectangle")
                            .font(.caption.weight(.semibold))
                    }
                }
                Spacer(minLength: 6)
                if voice.isSpeaking {
                    Button { voice.stopSpeaking() } label: {
                        Label("Vorlesen stoppen", systemImage: "stop.fill").font(.caption)
                    }
                } else if engine.isGenerating {
                    Text(hasMedia ? "Anhang nach der Antwort senden" : "Text als nächste Aufgabe einreihen")
                        .foregroundStyle(.secondary).font(.caption)
                }
            }.padding(.horizontal)
        }
    }

    private var attachmentMenu: some View {
        Menu {
            Button {
                Task {
                    await engine.suspendExpertCacheForUI()
                    showCamera = true
                }
            } label: { Label("Foto aufnehmen", systemImage: "camera") }
                .disabled(engine.composerImage != nil || !UIImagePickerController.isSourceTypeAvailable(.camera))
            Button {
                Task {
                    await engine.suspendExpertCacheForUI()
                    showPhotoPicker = true
                }
            } label: { Label("Foto auswählen", systemImage: "photo.on.rectangle") }
                .disabled(engine.composerImage != nil)
            PasteButton(supportedContentTypes: [.image]) { providers in
                guard let provider = providers.first, engine.composerImage == nil else { return }
                let id = engine.activeThreadId
                processingPhoto = true
                provider.loadObject(ofClass: UIImage.self) { item, _ in
                    Task { @MainActor in
                        defer { processingPhoto = false }
                        guard engine.activeThreadId == id, engine.composerImage == nil else { return }
                        guard let image = item as? UIImage else {
                            engine.lastError = "Das Bild konnte nicht eingefügt werden."
                            return
                        }
                        engine.composerImage = ImageRgbConverter.downsample(image: image, maxSide: 1600)
                    }
                }
            }.disabled(engine.composerImage != nil)
            if !engine.isTemporary {
                Button { knowledgeQuery = ""; sheet = .knowledge } label: { Label("Wissensablage", systemImage: "books.vertical") }
            }
            Button { sheet = .documents } label: {
                Label("Dokumente und Scans", systemImage: "doc.badge.plus")
            }.disabled(engine.composerDocument != nil)
        } label: {
            Image(systemName: hasMedia ? "paperclip.circle.fill" : "plus.circle")
                .frame(width: 38, height: 40).foregroundStyle(Color.foldAccent)
        }.accessibilityLabel("Dateien und Fotos anhängen").disabled(processingPhoto || voice.isListening || voice.isStarting)
    }

    private var mic: some View {
        Button {
            let prefix = engine.composerDraft
            let id = engine.activeThreadId
            let eligible = !hasText && !hasMedia && engine.searchMode == .offline && !engine.isRemoteMode
            let start = prefix.isEmpty || prefix.last?.isWhitespace == true ? prefix : prefix + " "
            voice.toggleListening(onTranscript: { text in
                guard engine.activeThreadId == id else { return }
                engine.composerDraft = start + text
            }, onFinal: { text in
                guard engine.activeThreadId == id else { return }
                engine.composerDraft = start + text
                if eligible && voice.autoSendAfterDictation && !engine.isGenerating && !hasMedia &&
                    engine.searchMode == .offline && !engine.isRemoteMode { submit() }
            })
        } label: {
            Image(systemName: voice.isStarting ? "hourglass" : voice.isListening ? "waveform.circle.fill" : "mic")
                .foregroundStyle(voice.isListening ? Color.red : Color.primary)
                .frame(width: 40, height: 40)
        }
        .accessibilityLabel(voice.isListening ? "Diktat beenden" : "Diktat starten")
        .contextMenu { Button("Sprache und Diktat") { sheet = .speech } }
    }

    private func photoPreview(_ photo: UIImage) -> some View {
        HStack(spacing: 10) {
            Image(uiImage: photo).resizable().scaledToFill().frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Fotovorschau")
            VStack(alignment: .leading, spacing: 3) {
                if engine.isRemoteMode || !engine.modelHasVision {
                    Text("Nur Text möglich. Lies den Text aus und entferne das Bild.").font(.caption)
                } else {
                    Picker("Bilddetails", selection: $engine.visionMaxTokens) {
                        ForEach([UInt32(64), 128, 192, 256], id: \.self) { tok in
                            Text("\(tok) Bildtokens").tag(tok)
                        }
                    }.controlSize(.small)
                }
                Button("Text aus Foto einfügen") {
                    processingPhoto = true
                    let id = engine.activeThreadId
                    Task {
                        defer { processingPhoto = false }
                        let result = await ImageRgbConverter.recognizeText(in: photo)
                        guard id == engine.activeThreadId, engine.composerImage === photo else { return }
                        if result.isEmpty { engine.lastError = "Auf dem Foto wurde kein Text erkannt." }
                        else {
                            engine.composerDraft += (hasText ? "\n\n" : "") + result
                        }
                    }
                }
                .font(.caption.bold()).disabled(processingPhoto || voice.isListening || voice.isStarting)
            }
            Spacer()
            Button {
                engine.composerImage = nil
                resumeIfNeeded()
            } label: { Image(systemName: "xmark.circle.fill").frame(width: 42, height: 42) }
                .accessibilityLabel("Foto entfernen")
        }.padding(.horizontal)
    }

    private func resumeIfNeeded() {
        if engine.composerImage == nil { engine.resumeExpertCacheAfterUI() }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        processingPhoto = true
        let id = engine.activeThreadId
        Task {
            defer { selectedPhotoItem = nil; processingPhoto = false }
            let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                if let file = try? await item.loadTransferable(type: TransferableImageFile.self) {
                    defer { try? FileManager.default.removeItem(at: file.url) }
                    if let image = ImageRgbConverter.downsample(url: file.url, maxSide: 1600) { return image }
                }
                guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
                return ImageRgbConverter.downsample(data: data, maxSide: 1600)
            }.value
            guard id == engine.activeThreadId, engine.composerImage == nil else { resumeIfNeeded(); return }
            if let image { engine.composerImage = image }
            else {
                engine.lastError = "Das Foto konnte nicht geladen werden."
                resumeIfNeeded()
            }
        }
    }

    private func openPython(_ command: ChatCommand? = nil) {
        endEditing()
        let current = command ?? ChatCommand.parse(engine.composerDraft)
        pythonSource = current?.name == "/python" ? current?.argument ?? "" : ""
        pythonCommand = current?.name == "/python" ? engine.composerDraft : nil
        sheet = .python
    }

    private func showCommands(suggested: String? = nil) {
        commandDraft = engine.composerDraft
        originalID = engine.activeThreadId
        proposal = suggested
        isDraftFocused = false
        sheet = .commands
    }

    private func handle(_ command: ChatCommand) {
        isDraftFocused = false
        if command.name == "/python" { openPython(command); return }
        guard !engine.isTemporary || command.name == "/diagramm" else {
            engine.lastError = "Dieser Kurzbefehl ist im temporären Chat deaktiviert."
            return
        }
        switch command.name {
        case "/live":
            liveRequest = command.argument
            sheet = .live
        case "/notiz", "/obsidian", "/projekte", "/tag", "/woche":
            notebookPage = ["/notiz": "capture", "/projekte": "project", "/tag": "day", "/woche": "weekly"][command.name] ??
                (command.argument.isEmpty ? "home" : "find")
            notebookSeed = ["capture", "find"].contains(notebookPage) ? command.argument : ""
            engine.composerDraft = command.argument
            sheet = .quickWiki
        case "/aufgaben", "/wissen", "/diagramm":
            if command.name == "/diagramm" {
                tableSource = command.argument
                sheet = .table
            } else {
                knowledgeQuery = command.argument
                engine.composerDraft = command.argument
                sheet = command.name == "/aufgaben" ? .queue : .knowledge
            }
            if command.argument.isEmpty { engine.composerDraft = "" }
        case "/hilfe", "/funktionen":
            if command.argument.isEmpty { engine.composerDraft = "" }
            showCommands()
        default:
            if hasMedia {
                engine.lastError = "Entferne für diesen Kurzbefehl zunächst den Anhang. Er bleibt im Entwurf."
                return
            }
            showCommands()
        }
    }

    private func submit(confirmed: Bool = false) {
        guard canSubmit else { return }
        let text = engine.composerDraft
        if let command = ChatCommand.parse(text) { handle(command); return }
        if engine.isGenerating {
            guard !hasMedia, engine.enqueuePrompt(text) else { return }
            engine.composerDraft = ""
        } else {
            if engine.isRemoteMode && engine.composerDocument != nil && !confirmed {
                confirmRemote = true
                return
            }
            let count = engine.messages.count
            engine.sendPrompt(text, image: engine.composerImage, document: engine.composerDocument, voice: voice)
            guard engine.isGenerating || engine.messages.count > count else { return }
            engine.composerDraft = ""
            engine.composerImage = nil
            engine.composerDocument = nil
            isPinnedToBottom = true
            isDraftFocused = false
        }
        acceptances += 1
    }
}

struct VoicePreferencesView: View {
    @EnvironmentObject var voice: VoiceManager

    var body: some View {
        Form {
            Section {
                Picker("Sprache", selection: $voice.voiceLocale) {
                    Text("Deutsch").tag("de-DE")
                    Text("Englisch").tag("en-US")
                    Text("Französisch").tag("fr-FR")
                    Text("Italienisch").tag("it-IT")
                    Text("Spanisch").tag("es-ES")
                    Text("Türkisch").tag("tr-TR")
                }
                Toggle("Nur auf diesem Gerät diktieren", isOn: $voice.deviceOnly)
                Label(voice.canDictateOffline ? "Lokale Erkennung verfügbar" : "Lokale Erkennung nicht verfügbar",
                      systemImage: voice.canDictateOffline ? "checkmark.shield" : "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Nach dem Diktieren senden", isOn: $voice.autoSendAfterDictation)
            } header: {
                Text("Diktat")
            } footer: {
                Text("Wenn du die lokale Beschränkung ausschaltest, kann iOS Sprache zur Erkennung an Apple senden. Automatisches Senden gilt nur für neue, leere Entwürfe im lokalen Modus ohne Websuche.")
            }
            Section("Vorlesen") {
                Toggle("Antworten automatisch vorlesen", isOn: $voice.autoSpeakEnabled)
                LabeledContent("Geschwindigkeit", value: String(format: "%.2f ×", voice.rateMultiplier))
                Slider(value: $voice.rateMultiplier, in: 0.65...1.5, step: 0.05)
                    .accessibilityLabel("Sprechgeschwindigkeit")
                Button {
                    if voice.isSpeaking { voice.stopSpeaking() }
                    else { voice.speakFullMessage(example) }
                } label: {
                    Label(voice.isSpeaking ? "Vorlesen beenden" : "Stimme testen", systemImage: voice.isSpeaking ? "stop.fill" : "speaker.wave.2")
                }
            }
        }
        .navigationTitle("Sprache und Diktat").navigationBarTitleDisplayMode(.inline)
    }

    private var example: String {
        switch voice.voiceLocale {
        case "en-US": return "This is how I will read your answers."
        case "fr-FR": return "Voici comment je lirai tes réponses."
        case "it-IT": return "Leggerò le tue risposte con questa voce."
        case "es-ES": return "Voy a leer las respuestas con esta voz."
        case "tr-TR": return "Yanıtlarını bu sesle okuyacağım."
        default: return "So klingt meine Stimme, wenn ich dir eine Antwort vorlese."
        }
    }
}

private struct ResearchMarkdown: FileDocument {
    static let kind = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    static var readableContentTypes: [UTType] { [kind] }
    let text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnknown) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

private struct ChatMessageRow: View {
    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager
    @AppStorage("tf.showStats") private var showStats = false
    @State private var copied = false
    @Environment(\.openURL) private var openSource
    @State private var failedSource = false
    @State private var exportReply = false
    @State private var exportFile = false
    @State private var exportFailure = false
    @State private var singleSource: String?
    let msg: ChatMessage

    private var user: Bool { msg.role == "user" }
    private var latest: Bool { engine.messages.last?.id == msg.id }
    private var waiting: Bool { latest && engine.isGenerating && !user }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if !user {
                    Image("FoldMark").resizable().scaledToFit().frame(width: 23, height: 23)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                }
                Text(user ? "Du" : engine.preferences.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(user ? Color.secondary : Color.primary)
                Spacer()
                MessageActionsView(message: msg)
            }
            if let att = msg.attachmentTitle, !att.isEmpty {
                ChatAttachmentLabel(title: att, document: msg.document)
            }
            if let img = msg.image {
                Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Angehängtes Bild")
            }
            if !msg.thinking.isEmpty {
                DisclosureGroup("Denkprozess anzeigen") {
                    Text(msg.thinking).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(.subheadline)
            }
            tools
            if msg.content.isEmpty && waiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(msg.thinking.isEmpty ? "Antwort wird vorbereitet …" : "Denkt nach …").font(.subheadline).foregroundStyle(.secondary)
                }
            } else if user {
                Text(verbatim: msg.content).textSelection(.enabled).lineSpacing(2)
            } else {
                MarkdownMessageView(text: stripIncompleteToolCall(msg.content))
            }
            if showStats && !msg.statsLine.isEmpty {
                Text(msg.statsLine).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            }
            if !user && !msg.content.isEmpty && !waiting { actions }
        }
        .padding(user ? 15 : 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(user ? Color.foldAccent.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.leading, user ? 24 : 0)
    }

    private var citationStatus: String {
        let local = msg.toolRecords.filter { $0.name == "obsidian" }.reduce(0) { count, rec in
            count + rec.output.split(separator: "\n").count
        }
        let web = msg.toolRecords.filter { $0.name == "web_search" }.count
        return DeepResearch.references(msg.content, web: web, notes: local)
    }

    private var report: String {
        let hits = msg.toolRecords.filter { $0.name == "web_search" }
        guard !hits.isEmpty else { return msg.content }
        let info = msg.toolRecords.first { $0.name == "research" }?.argumentsSummary ?? "Webrecherche"
        let list = hits.enumerated().compactMap { i, record -> String? in
            guard let url = FoldSearch.address(record.argumentsSummary) else { return nil }
            let title = String(record.output.split(separator: "\n").first ?? "")
                .replacingOccurrences(of: "[[", with: "［［").replacingOccurrences(of: "<", with: "‹")
            return "\(i + 1). \(title)\n   <\(url.absoluteString)>"
        }
        let notes = msg.toolRecords.filter { $0.name == "obsidian" }.flatMap { $0.output.split(separator: "\n") }
        let local = notes.enumerated().map { "[N\($0.offset + 1)] \($0.element)" }.joined(separator: "\n")
        return msg.content + "\n\n## Quellen\n\n" + info + "\n\n" + list.joined(separator: "\n")
            + (local.isEmpty ? "" : "\n\n## Lokale Belege\n\n" + local)
            + "\n\n## Quellenprüfung\n\n" + citationStatus
    }

    @ViewBuilder private var tools: some View {
        if msg.toolRecords.contains(where: { $0.name == "web_search" }) {
            SourceCards(records: msg.toolRecords, allowSave: !engine.isTemporary && !waiting) { source in
                singleSource = source
                exportReply = true
            }
            if let info = msg.toolRecords.first(where: { $0.name == "research" }) {
                Text(verbatim: info.argumentsSummary).font(.caption).foregroundStyle(.secondary)
                if info.isError { Text(verbatim: info.output).font(.caption).foregroundStyle(.orange) }
                if !waiting && !msg.content.isEmpty {
                    Text(verbatim: citationStatus).font(.caption).foregroundStyle(.secondary)
                    ShareLink(item: report) { Label("Bericht mit Belegen teilen", systemImage: "square.and.arrow.up").font(.caption.bold()) }
                    Button { exportFailure = false; exportFile = true } label: {
                        Label("Als Markdown sichern", systemImage: "doc.badge.arrow.up").font(.caption.bold())
                    }.fileExporter(isPresented: $exportFile, document: ResearchMarkdown(report),
                                    contentType: ResearchMarkdown.kind, defaultFilename: "TensorFold-Recherche") { result in
                        if case .failure = result { exportFailure = true }
                    }
                    if exportFailure { Text("Datei konnte nicht gespeichert werden. Prüfe den Zielordner.").font(.caption).foregroundStyle(.orange) }
                }
            }
        }
        ForEach(msg.toolRecords.filter { $0.name == "obsidian" }) { rec in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: rec.argumentsSummary).font(.footnote)
                    if failedSource { Text("Quelle nicht mehr verfügbar. Prüfe die Freigabe und den Vault-Namen.").font(.caption).foregroundStyle(.orange) }
                    ForEach(Array(rec.output.split(separator: "\n").enumerated()), id: \.offset) { i, path in
                        if let list = rec.citations, list.indices.contains(i) {
                            VaultCitationRow(mark: list[i], number: i + 1, path: String(path))
                        } else {
                            Button {
                                guard engine.isUnlocked, !engine.isTemporary, engine.deviceAccess.mode != .off,
                                      let url = engine.obsidian.sourceURL(String(path)) else { failedSource = true; return }
                                openSource(url) { ok in failedSource = !ok }
                            } label: { Text(verbatim: "[N\(i + 1)] \(path)").font(.caption).multilineTextAlignment(.leading) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label(rec.output.isEmpty ? (rec.isError ? "Obsidian · Prüfen" : "Obsidian · Keine Treffer") :
                      "Obsidian · \(rec.output.split(separator: "\n").count) Quellen", systemImage: "diamond.fill")
                    .font(.caption.bold()).foregroundStyle(rec.isError ? Color.orange : Color.purple)
            }
        }
        ForEach(msg.toolRecords.filter { $0.name != "web_search" && $0.name != "obsidian" && $0.name != "research" }) { rec in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Eingabe: \(rec.argumentsSummary)").foregroundStyle(.secondary)
                    Text(verbatim: rec.output).foregroundStyle(rec.isError ? Color.red : Color.primary)
                        .textSelection(.enabled)
                }
                .font(.system(.caption, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label(String(format: "%@ · %.0f ms", rec.name, rec.durationMs),
                      systemImage: rec.isError ? "exclamationmark.triangle" : "wrench.and.screwdriver")
                    .font(.caption.bold()).foregroundStyle(rec.isError ? Color.red : Color.secondary)
            }
            .padding(9).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button {
                UIPasteboard.general.string = msg.content
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 44, height: 42)
            }
            .accessibilityLabel(copied ? "Kopiert" : "Antwort kopieren")
            .sensoryFeedback(.success, trigger: copied) { _, flag in flag }
            Button {
                if voice.isSpeaking { voice.stopSpeaking() }
                else { voice.speakFullMessage(msg.content) }
            } label: {
                Image(systemName: voice.isSpeaking ? "stop.circle" : "speaker.wave.2").frame(width: 44, height: 42)
            }
            .disabled(voice.isListening || voice.isStarting)
            .accessibilityLabel(voice.isSpeaking ? "Vorlesen beenden" : "Antwort vorlesen")
            if !engine.isTemporary {
                Button { singleSource = nil; exportReply = true } label: {
                    Image(systemName: "diamond").frame(width: 40, height: 42)
                }
                .accessibilityLabel("Antwort in Obsidian speichern")
                .sheet(isPresented: $exportReply) {
                    NavigationStack {
                        ObsidianView(reply: singleSource ?? report)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Schließen") { exportReply = false }
                                }
                            }
                    }
                }
            }
            if latest && !engine.isGenerating && engine.canChat {
                Button {
                    regenerate()
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 42)
                }
                .accessibilityLabel("Antwort neu erstellen")
                if msg.hitMaxOutput && !engine.isRemoteMode {
                    Spacer()
                    Button("Weiterschreiben") { engine.continueLastMessage(voice: voice) }
                        .buttonStyle(.bordered).controlSize(.small).foregroundStyle(Color.foldAccent)
                }
            }
        }
        .font(.subheadline).buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private func regenerate() {
        guard latest, !engine.isGenerating else { return }
        voice.stopSpeaking()
        engine.regenerateLastMessage(voice: voice)
    }

    private func stripIncompleteToolCall(_ raw: String) -> String {
        var s = ToolRuntime.parseToolCalls(from: raw).cleanedText
        if let start = s.range(of: "<tool_call>") {
            s = String(s[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

}

extension Color {
    static let foldAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.41, green: 0.90, blue: 0.79, alpha: 1)
        : UIColor(red: 0.0, green: 0.40, blue: 0.36, alpha: 1)
    })
}
private struct FoldBanner: View {
    let title: String
    let detail: String
    let symbol: String
    var body: some View {
        HStack(spacing: 15) {
            Image(systemName: symbol).font(.title2.weight(.medium))
                .foregroundStyle(Color(red: 0.56, green: 1, blue: 0.88))
                .frame(width: 48, height: 48).background(.white.opacity(0.10), in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(.title3, design: .rounded, weight: .bold))
                Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.03, green: 0.14, blue: 0.19), Color(red: 0.04, green: 0.32, blue: 0.31)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 22))
    }
}
private struct FoldStart: View {
    @EnvironmentObject var engine: EngineManager
    @Environment(\.dynamicTypeSize) private var fontSize
    let editing: Bool
    let insert: (String) -> Void

    var body: some View {
        VStack(spacing: 18) {
            if editing {
                Image("FoldMark").resizable().scaledToFit().frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                if engine.canChat {
                    Label(engine.isRemoteMode ? "Antworten von deinem PC" : "Antworten auf diesem Gerät",
                          systemImage: engine.isRemoteMode ? "desktopcomputer" : "iphone")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Image("FoldMark").resizable().scaledToFit().frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .shadow(color: Color.foldAccent.opacity(0.16), radius: 15, y: 7).accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text("Was hast du vor?")
                        .font(.system(.title, design: .rounded, weight: .bold)).multilineTextAlignment(.center)
                    if engine.canChat {
                        Label(engine.isRemoteMode ? "Antworten von deinem PC" : "Antworten auf diesem Gerät",
                              systemImage: engine.isRemoteMode ? "desktopcomputer" : "iphone")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                }
            }
            if engine.composerDraft.isEmpty && !editing {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: fontSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                    suggestion("text.alignleft", "Zusammenfassen", "Fasse diesen Text kurz zusammen und nenne offene Fragen.\n")
                    suggestion("chevron.left.forwardslash.chevron.right", "Code prüfen", "Prüfe meinen Code und erkläre, was ich ändern sollte.\n")
                    suggestion("lightbulb", "Etwas verstehen", "Erkläre mir mit einem einfachen Beispiel, wie das funktioniert.\n")
                    suggestion("checklist", "Plan erstellen", "Erstelle einen konkreten Plan für dieses Vorhaben.\n")
                }
            }
        }
        .padding(.top, 14).frame(maxWidth: 520).frame(maxWidth: .infinity)
    }

    private func suggestion(_ icon: String, _ name: String, _ prompt: String) -> some View {
        Button { insert(prompt) } label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Image(systemName: icon).foregroundStyle(Color.foldAccent).font(.title3.weight(.medium))
                    Spacer()
                    Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
                }.accessibilityHidden(true)
                Text(name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain)
    }
}

private struct SearchControls: View {
    @EnvironmentObject var engine: EngineManager
    @ObservedObject var access: DeviceAccess
    let compact: Bool
    let python: () -> Void
    let device: () -> Void
    let obsidian: () -> Void
    @State private var pending: SearchMode = .offline
    @State private var consent = false

    private var name: String {
        if engine.isRemoteMode { return "PC" }
        return engine.searchMode == .deep ? "Deep" : (engine.searchMode == .full ? "Voll" : engine.searchMode.rawValue)
    }

    private var permissionText: String {
        let detail = pending == .deep ? "Deep Research sucht in mehreren Schritten mit Begriffen deiner Frage. Es öffnet bis zu acht öffentliche Seiten und vergleicht Belege und Gegenargumente. Die Seiten sehen deine IP-Adresse." : pending == .full
            ? "Vollzugriff durchsucht das öffentliche Web und öffnet bis zu sechs HTTPS-Quellen pro Anfrage. Bei der Suche erhalten die Zielseiten deine IP-Adresse."
            : (pending == .auto ? "Auto sucht bei passenden Stichwörtern und direkten Links." : "Web sucht bei allgemeinen Textfragen und öffnet direkte HTTPS-Links.")
        return detail + "\n\nSuchtexte gehen an FreeSerp, auch bei Diktat, Wiederholungen und eingereihten Nachrichten. Direkte Links gehen an die jeweilige Seite. Anhänge und der Chatverlauf werden nicht mitgesendet. Bitte keine vertraulichen Angaben eingeben. Gilt bis zum Umschalten oder Neustart."
    }

    var body: some View {
        Menu {
            Section("Webzugriff") {
                if engine.isRemoteMode {
                    Label("Websuche im PC-Modus aus", systemImage: "desktopcomputer")
                } else {
                    ForEach(SearchMode.allCases, id: \.rawValue) { mode in
                        Button {
                            if mode == .offline { engine.searchMode = mode }
                            else if mode != engine.searchMode { pending = mode; consent = true }
                        } label: {
                            Label(mode.rawValue, systemImage: engine.searchMode == mode ? "checkmark" : "globe")
                        }
                        .disabled(engine.isGenerating)
                    }
                }
            }
            Section("Python") {
                Toggle("Python für KI-Antworten", isOn: $engine.pythonEnabled)
                    .disabled(engine.isGenerating)
                Button(action: python) { Label("Python-Konsole", systemImage: "chevron.left.forwardslash.chevron.right") }
            }
            Section("iPhone") {
                Button(action: obsidian) { Label("Obsidian", systemImage: "diamond") }
                Button(action: device) {
                    Label("Gerätezugriff · " + access.mode.rawValue, systemImage: "iphone")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: engine.isRemoteMode ? "desktopcomputer" : (engine.searchMode == .offline ? "globe" : "globe.europe.africa.fill"))
                if !compact { Text(name).lineLimit(1) }
                if engine.pythonEnabled { Text("Py").font(.caption2.bold()) }
                if access.mode == .all && !compact { Image(systemName: "lock.open.fill") }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).frame(minWidth: 38, minHeight: 40)
            .background(Color.foldAccent.opacity(0.10), in: Capsule())
        }
        .accessibilityLabel("Web, Python und Gerätezugriff")
        .accessibilityValue(name + (engine.pythonEnabled ? ", Python an" : "") + ", " + access.mode.rawValue)
        .alert("Webzugriff aktivieren?", isPresented: $consent) {
            Button("Abbrechen", role: .cancel) {}
            Button(pending.rawValue + " aktivieren") {
                if !engine.isTemporary && !engine.isRemoteMode && !engine.isGenerating { engine.searchMode = pending }
            }
        } message: { Text(permissionText) }
    }
}

private struct SourceCards: View {
    let records: [ToolExecutionRecord]
    let allowSave: Bool
    let save: (String) -> Void
    var body: some View {
        DisclosureGroup {
            ForEach(records.filter { $0.name == "web_search" }) { rec in
                if let url = FoldSearch.address(rec.argumentsSummary) {
                    let parts = rec.output.split(separator: "\n", maxSplits: 1)
                    VStack(alignment: .leading, spacing: 5) {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: String(parts.first ?? "")).font(.subheadline.bold()).multilineTextAlignment(.leading)
                                Label(url.host ?? "", systemImage: "arrow.up.right.square").font(.caption)
                            }
                        }
                        if parts.count > 1 { Text(verbatim: String(parts[1])).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                        if allowSave {
                            Button {
                                let clean = rec.output.replacingOccurrences(of: #"[\[\]{}<>!|]"#, with: " ", options: .regularExpression)
                                let quote = clean.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
                                save("## Quelle\n\n<" + url.absoluteString + ">\n\n" + quote + "\n\n## Eigene Einordnung\n\n")
                            } label: {
                                Label("Auszug in Obsidian speichern", systemImage: "diamond").font(.caption.bold())
                            }.buttonStyle(.borderless)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }
            }
        } label: {
            Label("Quellen (\(records.filter { $0.name == "web_search" }.count))", systemImage: "globe").font(.subheadline.bold())
        }.padding(12).background(Color.foldAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }
}
