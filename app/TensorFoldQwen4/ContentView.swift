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
                        ProbeView()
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
                    ProbeView()
                        .tabItem { Label("Diagnose", systemImage: "waveform.path.ecg") }
                        .tag(0)

                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HistoryNotice()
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
            Section("Workspace") {
                sidebarNavRow(
                    title: "Chat",
                    icon: "bubble.left.and.bubble.right",
                    badge: engine.isGenerating ? "Live" : (engine.loadedModelName != nil ? "Ready" : nil),
                    tag: 2
                )
                sidebarNavRow(
                    title: "Models",
                    icon: "externaldrive",
                    badge: engine.localModels.isEmpty ? nil : "\(engine.localModels.count)",
                    tag: 1
                )
                sidebarNavRow(
                    title: "Probe & Display",
                    icon: "cpu",
                    badge: engine.displayMetrics.hasVerticalFold ? "Book" : (engine.displayMetrics.hasHorizontalFold ? "Flex" : nil),
                    tag: 0
                )
            }

            Section("Engine Status") {
                if let loaded = engine.loadedModelName {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(engine.isGenerating ? Color.orange : Color.green)
                                .frame(width: 8, height: 8)
                            Text(loaded)
                                .font(.caption.bold())
                                .lineLimit(2)
                        }
                        if engine.currentContextCapacity > 0 {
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
                        Label("Load a Model Pack", systemImage: "square.and.arrow.down")
                            .font(.subheadline)
                    }
                }
            }

            Section("Conversations") {
                if filteredThreads.isEmpty {
                    Text(searchText.isEmpty ? "Start chatting and threads will save here." : "No matching chats.")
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
                                            Text("Active")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.foldAccent.opacity(0.15))
                                                .foregroundStyle(Color.foldAccent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Text("\(thread.messages.count) msgs")
                                        Text(thread.updatedAt, style: .relative)
                                        if !thread.compactedSummary.isEmpty {
                                            Text("Compacted")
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
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                engine.deleteThread(thread)
                            } label: {
                                Label("Delete", systemImage: "trash")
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
        case .regular: return "Regular"
        case .compact: return "Compact"
        default: return "Unspecified"
        }
    }

    var body: some View {
        NavigationStack {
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
                    Text("Runs on demand so normal app launch opens directly into Chat.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Dual Display & Fold Geometry") {
                    let dm = engine.displayMetrics
                    LabeledContent("Display Mode", value: dm.postureDescription)
                    LabeledContent("Active Layout", value: (horizontalSizeClass == .regular || dm.isWideCanvas) ? "2-Pane Dual Display" : "Compact Tabs")
                    LabeledContent("Window Size", value: "\(Int(dm.width)) x \(Int(dm.height)) pt")
                    LabeledContent("Size Classes (H / V)", value: "\(sizeClassName(horizontalSizeClass)) / \(sizeClassName(verticalSizeClass))")
                    if dm.divisionRect != .zero {
                        let r = dm.divisionRect
                        LabeledContent("Fold Division Region", value: "x:\(Int(r.minX)) y:\(Int(r.minY)) (\(Int(r.width))x\(Int(r.height)) pt)")
                    } else {
                        LabeledContent("Fold Division Region", value: "None (Flat / Single)")
                    }
                    LabeledContent("Active Occlusion Regions", value: "\(dm.occlusionCount)")
                }

                if let p = engine.probe {
                    Section("Apple Silicon GPU & Metal 4") {
                        LabeledContent("Device", value: p.deviceName)
                        LabeledContent("Architecture", value: "\(p.archName) (gen \(p.gpuGeneration))")
                        LabeledContent("OS Version", value: p.osVersion)
                        LabeledContent("Metal 4 Queue", value: p.hasMetal4 ? "YES" : "NO")
                        LabeledContent("Metal 4 NAX Tensor Units", value: p.hasTensorUnits ? "YES" : "NO")
                        LabeledContent("Qwen4 Shaders Compiled", value: "\(p.shadersPassed)/\(p.shadersTotal) (\(String(format: "%.0f ms", p.shaderCompileMs)))")
                    }

                    Section("Memory Ceiling (Live)") {
                        LabeledContent("Physical RAM", value: String(format: "%.2f GiB", p.physicalMemoryGiB))
                        LabeledContent("os_proc_available_memory", value: String(format: "%.2f GiB", p.procAvailableMemoryGiB))
                        LabeledContent("Metal Recommended Working Set", value: String(format: "%.2f GiB", p.recommendedMaxWorkingSetGiB))
                        LabeledContent("Metal Max Buffer Length", value: String(format: "%.2f GiB", p.maxBufferLengthGiB))
                        LabeledContent("Process Physical Footprint", value: String(format: "%.3f GiB", p.physFootprintGiB))
                    }

                    Section("Qwen4 Metal 4 Shader Compile Report") {
                        Text(p.shaderReport)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                if let r = engine.memoryRamp {
                    Section("Safe Metal Allocation Ramp") {
                        LabeledContent("Peak Allocated (128 MiB steps)", value: "\(r.allocatedMB) MiB (\(String(format: "%.2f GiB", Double(r.allocatedMB) / 1024.0)))")
                        LabeledContent("Metal Allocated at Peak", value: String(format: "%.2f GiB", r.metalAllocatedAtPeakGiB))
                        LabeledContent("Footprint at Peak", value: String(format: "%.2f GiB", r.physFootprintAtPeakGiB))
                        LabeledContent("Available Before -> Peak -> After", value: String(format: "%.2f -> %.2f -> %.2f GiB", r.procAvailableBeforeGiB, r.procAvailableAtPeakGiB, r.procAvailableAfterGiB))
                        LabeledContent("Stop Reason", value: r.stoppedByHeadroom ? "Headroom Guard" : (r.stoppedByAllocFail ? "Alloc Fail" : "Target Reached"))
                    }
                }

                if let n = engine.nvmeBench {
                    Section("NVMe Uncached pread() Benchmark") {
                        LabeledContent("4 KB Random (PLE lookup)", value: String(format: "%.1f us (%.0f IOPS)", n.ple4kbAvgUs, n.ple4kbIops))
                        LabeledContent("768 KB Random (2bpw Expert)", value: String(format: "%.2f ms (%.0f MB/s)", n.expert768kbAvgMs, n.expert768kbMBs))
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
            .map(String.init) ?? "Model Pack"
    }

    var body: some View {
        NavigationStack {
            List {
                if let err = engine.lastError {
                    Section("Error") {
                        Text(err).foregroundStyle(.red).font(.caption)
                    }
                }

                FoldBanner(title: modelStatus, detail: modelDetail,
                           symbol: engine.loadedModelName == nil ? "square.stack.3d.up.fill" : "checkmark.circle.fill")
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                if engine.isDownloading || !engine.downloadStatus.isEmpty {
                    Section("Übertragung") {
                        if engine.isDownloading {
                            ProgressView(value: engine.downloadProgress) {
                                Text("Download")
                            } currentValueLabel: {
                                Text(engine.downloadProgress, format: .percent.precision(.fractionLength(1))).monospacedDigit()
                            }
                        }
                        Text(engine.downloadStatus).font(.caption).foregroundStyle(.secondary)
                        if engine.isDownloading {
                            Button("Download abbrechen", role: .destructive) { engine.cancelDownload() }
                        }
                    }
                }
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
                                    Text(m.name.hasPrefix("Qwen4-35B-A3B-") ? "Qwen4 · 35B" : m.name).font(.headline)
                                    if m.name.hasPrefix("Qwen4-35B-A3B-") { Text(String(m.name.dropFirst("Qwen4-35B-A3B-".count))).font(.caption).foregroundStyle(.secondary) }
                                    Text(String(format: "%.2f GiB (%d files)%@", Double(m.totalBytes) / (1024*1024*1024), m.fileCount, m.hasVisionShard ? " - Vision" : ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if engine.loadedModelName == m.name {
                                    Button("Entladen") { engine.unloadModel() }.buttonStyle(.bordered).disabled(engine.isGenerating)
                                } else {
                                    Button("Laden") { engine.loadModel(m) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                                        .disabled(engine.isLoadingModel)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !engine.isLinkedModel(m) {
                                    Button(role: .destructive) {
                                        engine.deleteLocalModel(m)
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
                        Text("2,048").tag(UInt32(2048))
                        Text("4,096").tag(UInt32(4096))
                        Text("8,192").tag(UInt32(8192))
                        Text("16,384").tag(UInt32(16384))
                        Text("32,768").tag(UInt32(32768))
                    }
                    Picker("Max. Ausgabetokens", selection: $engine.maxNewTokens) {
                        Text("512").tag(UInt32(512))
                        Text("1,024").tag(UInt32(1024))
                        Text("2,048").tag(UInt32(2048))
                        Text("4,096").tag(UInt32(4096))
                        Text("8,192").tag(UInt32(8192))
                        Text("16,384").tag(UInt32(16384))
                    }
                    Picker("GPU-Cache", selection: $engine.expertCacheMB) {
                        Text("Auto (from Jetsam headroom)").tag(UInt32(0))
                        Text("256 MiB (minimal)").tag(UInt32(256))
                        Text("384 MiB (safe)").tag(UInt32(384))
                        Text("512 MiB").tag(UInt32(512))
                        Text("768 MiB").tag(UInt32(768))
                        Text("1,024 MiB").tag(UInt32(1024))
                        Text("1,536 MiB").tag(UInt32(1536))
                        Text("2,048 MiB").tag(UInt32(2048))
                        Text("3,072 MiB").tag(UInt32(3072))
                        Text("4,096 MiB").tag(UInt32(4096))
                        Text("6,144 MiB").tag(UInt32(6144))
                        Text("8,192 MiB").tag(UInt32(8192))
                        Text("10,240 MiB").tag(UInt32(10240))
                    }
                    Picker("Bilddetails", selection: $engine.visionMaxTokens) {
                        Text("64 tokens (fastest, ~256px)").tag(UInt32(64))
                        Text("128 tokens (fast, ~384px)").tag(UInt32(128))
                        Text("192 tokens (balanced, ~448px)").tag(UInt32(192))
                        Text("256 tokens (high detail, ~512px)").tag(UInt32(256))
                    }
                    Toggle("Kontext bei 85 % kürzen", isOn: $engine.autoCompactEnabled)
                    Toggle("OTF Q8 Decode Backbone", isOn: $engine.useQ8Backbone)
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
                    Toggle("Antworten vorlesen", isOn: $voice.autoSpeakEnabled)
                    Toggle("Nach dem Diktieren senden", isOn: $voice.autoSendAfterDictation)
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
                    TextField("owner/repo", text: $engine.hfRepoId, axis: .vertical)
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

                    Button {
                        isFieldFocused = false
                        dismissKeyboard()
                        engine.downloadPackFromHuggingFace()
                    } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill")
                            Text(engine.isDownloading ? "Download läuft" : (installed ? "Download prüfen oder fortsetzen" : "Modell herunterladen"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(engine.isDownloading || engine.hfRepoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                }

                Section { DisclosureGroup("Über WLAN vom Computer laden", isExpanded: $lan) {
                    TextField("http://<mac-ip>:8765", text: $engine.downloadURLText)
                        .focused($isFieldFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            isFieldFocused = false
                            dismissKeyboard()
                            engine.fetchLanPacks()
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        isFieldFocused = false
                        dismissKeyboard()
                        engine.fetchLanPacks()
                    } label: {
                        HStack {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text(engine.isFetchingLanPacks ? "Browsing LAN Packs..." : "Browse LAN Packs")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(engine.isFetchingLanPacks || engine.downloadURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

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
                                        Text(String(format: "%.2f GiB - %@ (%d files)%@", Double(pack.total_bytes) / (1024*1024*1024), pack.format, pack.file_count, pack.has_vision ? " - Vision" : ""))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(installed ? "Verify" : "Download")
                                        .font(.caption.bold())
                                        .foregroundStyle(engine.isDownloading ? Color.secondary : Color.foldAccent)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(engine.isDownloading)
                        }
                    } else {
                        Button("Download Default LAN Pack") {
                            isFieldFocused = false
                            dismissKeyboard()
                            engine.downloadPackFromLAN()
                        }
                        .disabled(engine.isDownloading || engine.downloadURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isFieldFocused {
                        Button("Done") {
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
                        Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down")
                    }
                }
            }
            .navigationTitle("Modelle").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ChatScrollMetrics: Equatable {
    let contentHeight: CGFloat
    let visibleHeight: CGFloat
    let distanceFromBottom: CGFloat
}

struct ChatView: View {
    var isDualPane: Bool = false

    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager

    @State private var allowNextNewline = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showDocumentPicker = false
    @State private var showChatHistory = false
    @State private var copiedMessageId: UUID?
    @State private var isPinnedToBottom = true
    @State private var isUserScrolling = false
    @FocusState private var isDraftFocused: Bool

    private var streamingScrollKey: Int {
        guard let last = engine.messages.last else { return 0 }
        return last.content.count + last.thinking.count + last.toolRecords.count * 1024 + last.statsLine.count
    }

    private var contextFillFraction: Double {
        guard engine.currentContextCapacity > 0 else { return 0 }
        return min(1.0, Double(engine.currentContextPos) / Double(engine.currentContextCapacity))
    }

    private var contextBarColor: Color {
        if contextFillFraction >= 0.85 { return .red }
        if contextFillFraction >= 0.65 { return .orange }
        return .blue
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !engine.liveHud.isEmpty {
                    VStack(spacing: 3) {
                        HStack(spacing: 6) {
                            Text(engine.liveHud)
                                .font(.system(.caption2, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            if !engine.compactedSummary.isEmpty {
                                Text("Compacted")
                                    .font(.system(.caption2, design: .rounded).bold())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.purple.opacity(0.2))
                                    .foregroundStyle(.purple)
                                    .clipShape(Capsule())
                            }
                        }
                        if engine.currentContextCapacity > 0 {
                            ProgressView(value: contextFillFraction)
                                .tint(contextBarColor)
                                .scaleEffect(y: 0.6, anchor: .center)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial)
                }

                if engine.scanningModels && engine.loadedModelName == nil {
                    ProgressView("Lokale Modelle werden gesucht …").padding()
                } else if engine.isLoadingModel {
                    VStack(spacing: 8) {
                        ProgressView(value: Double(engine.loadProgress))
                        Text("Lade \(engine.loadDetail) (\(engine.loadStage)) …")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding()
                } else if engine.loadedModelName == nil {
                    FoldBanner(title: "TensorFold", detail: engine.localModels.isEmpty ? "Verknüpfe dein vorhandenes Modell unter „Modelle“." : "Dein Modell ist gespeichert. Lade es, um zu chatten.", symbol: "square.stack.3d.up.fill")
                        .padding(.horizontal)
                    Button("Modelle öffnen") {
                        isDraftFocused = false
                        dismissKeyboard()
                        engine.selectedTab = 1
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top, 10)

                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if engine.messages.isEmpty && engine.loadedModelName != nil && !engine.isLoadingModel {
                                FoldStart { draft in
                                    engine.composerDraft = draft
                                    isDraftFocused = true
                                }.disabled(!engine.composerDraft.isEmpty || engine.isGenerating)
                            }
                            ForEach(engine.messages) { msg in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 12) {
                                        Label(msg.role == "user" ? "Du" : "Qwen4", systemImage: msg.role == "user" ? "person.fill" : "square.stack.3d.up.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(msg.role == "user" ? Color.secondary : Color.foldAccent)

                                        Spacer()
                                        if msg.role == "assistant", !msg.content.isEmpty {
                                            Button {
                                                UIPasteboard.general.string = msg.content
                                                copiedMessageId = msg.id
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                                    if copiedMessageId == msg.id { copiedMessageId = nil }
                                                }
                                            } label: {
                                                Image(systemName: copiedMessageId == msg.id ? "checkmark" : "doc.on.doc")
                                                    .font(.caption)
                                                    .foregroundStyle(copiedMessageId == msg.id ? .green : .secondary)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Copy message")

                                            if msg.id == engine.messages.last?.id && !engine.isGenerating {
                                                Button {
                                                    voice.stopSpeaking()
                                                    engine.regenerateLastMessage(voice: voice)
                                                } label: {
                                                    Image(systemName: "arrow.clockwise")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel("Regenerate reply")
                                            }

                                            Button {
                                                if voice.isSpeaking {
                                                    voice.stopSpeaking()
                                                } else {
                                                    voice.speakFullMessage(msg.content)
                                                }
                                            } label: {
                                                Image(systemName: voice.isSpeaking ? "stop.circle" : "speaker.wave.2")
                                                    .font(.caption)
                                            }
                                            .buttonStyle(.plain)
                                            .foregroundStyle(.secondary)
                                        }
                                    }

                                    if let att = msg.attachmentTitle, !att.isEmpty {
                                        ChatAttachmentLabel(title: att, document: msg.document)
                                    }

                                    if let img = msg.image {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(maxHeight: 200)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }

                                    if !msg.thinking.isEmpty {
                                        DisclosureGroup("Thinking (\(msg.thinking.count) chars)") {
                                            Text(msg.thinking)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }

                                    if msg.toolRecords.contains(where: { $0.name == "web_search" }) {
                                        SourceCards(records: msg.toolRecords)
                                    }
                                    if !msg.toolRecords.isEmpty {
                                        ForEach(msg.toolRecords.filter { $0.name != "web_search" }) { rec in
                                            DisclosureGroup {
                                                VStack(alignment: .leading, spacing: 4) {
                                                    Text("Args: \(rec.argumentsSummary)")
                                                        .font(.system(.caption2, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                    Text(rec.output)
                                                        .font(.system(.caption2, design: .monospaced))
                                                        .foregroundStyle(rec.isError ? .red : .primary)
                                                        .textSelection(.enabled)
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                }
                                                .padding(.top, 2)
                                            } label: {
                                                Label(
                                                    String(format: "%@ (%.0f ms)", rec.name, rec.durationMs),
                                                    systemImage: rec.isError ? "exclamationmark.triangle" : "wrench.and.screwdriver"
                                                )
                                                .font(.caption.bold())
                                                .foregroundStyle(rec.isError ? .red : .orange)
                                            }
                                            .padding(6)
                                            .background(Color.orange.opacity(0.08))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }

                                    if msg.content.isEmpty && engine.isGenerating {
                                        Text("...")
                                            .foregroundStyle(.secondary)
                                    } else if msg.role == "assistant" {
                                        MarkdownMessageView(text: stripIncompleteToolCall(msg.content))
                                    } else {
                                        Text(msg.content)
                                            .textSelection(.enabled)
                                    }

                                    if !msg.statsLine.isEmpty {
                                        Text(msg.statsLine)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }

                                    if msg.role == "assistant" && msg.hitMaxOutput && msg.id == engine.messages.last?.id && !engine.isGenerating {
                                        Button {
                                            engine.continueLastMessage(voice: voice)
                                        } label: {
                                            Label("Continue Writing", systemImage: "arrow.right.circle.fill")
                                                .font(.caption.bold())
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                        .padding(.top, 2)
                                    }
                                }
                                .padding(msg.role == "user" ? 15 : 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(msg.role == "user" ? Color.foldAccent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                                .padding(.leading, msg.role == "user" ? 22 : 0)
                                .padding(.vertical, 4)

                                .id(msg.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("chat-bottom")
                        }
                        .padding()
                        .frame(maxWidth: isDualPane ? 860 : .infinity, minHeight: 200, alignment: .topLeading)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            isDraftFocused = false
                            dismissKeyboard()
                        }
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
                        if isPinnedToBottom && (newValue.contentHeight > oldValue.contentHeight || newValue.visibleHeight < oldValue.visibleHeight) {
                            proxy.scrollTo("chat-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: engine.messages.count) { _, _ in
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
                                    .foregroundStyle(.white, .blue)
                                    .shadow(radius: 3)
                            }
                            .padding(.trailing, 14)
                            .padding(.bottom, 10)
                            .accessibilityLabel("Scroll to bottom")
                        }
                    }
                }

                if engine.displayMetrics.hasHorizontalFold && !isDraftFocused {
                    HStack(spacing: 6) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.35))
                            .frame(width: 44, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: max(18, engine.displayMetrics.divisionRect.height))
                    .background(Color.secondary.opacity(0.06))
                }

                if !engine.statusBanner.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.75)
                        Text(engine.statusBanner).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                if let err = engine.lastError ?? voice.voiceError {
                    Text(err).font(.caption).foregroundStyle(.red).padding(.horizontal)
                }

                if let preview = engine.composerImage {
                    HStack(spacing: 8) {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Text("Photo (\(Int(preview.size.width))x\(Int(preview.size.height)))")
                                    .font(.caption.bold())
                                if !engine.modelHasVision {
                                    Text("No vision shard")
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                            HStack(spacing: 4) {
                                ForEach([UInt32(64), 128, 192, 256], id: \.self) { tok in
                                    Button("\(tok)t") {
                                        engine.visionMaxTokens = tok
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(engine.visionMaxTokens == tok ? Color.foldAccent : Color.secondary.opacity(0.2))
                                    .foregroundStyle(engine.visionMaxTokens == tok ? Color.white : Color.primary)
                                    .clipShape(Capsule())
                                }
                                Button("OCR") {
                                    Task {
                                        let ocr = await ImageRgbConverter.recognizeText(in: preview)
                                        await MainActor.run {
                                            if ocr.isEmpty {
                                                engine.lastError = "No text detected in photo."
                                            } else {
                                                let prefix = engine.composerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\(engine.composerDraft)\n\n"
                                                engine.composerDraft = "\(prefix)[OCR text from photo]:\n\(ocr)"
                                            }
                                        }
                                    }
                                }
                                .font(.caption2.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.2))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                            }
                        }
                        Spacer()
                        Button {
                            engine.composerImage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial)
                }

                if let doc = engine.composerDocument {
                    DocumentPreview(document: doc)
                }

                if engine.loadedModelName != nil { SearchControls() }
                composerBar
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle(engine.loadedModelName == nil ? "TensorFold" : "Qwen4 · 35B")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: isDualPane) { _, wide in
                if wide {
                    showChatHistory = false
                }
            }
            .toolbar {
                if !isDualPane {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showChatHistory = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                        }
                        .disabled(engine.isGenerating)
                        .accessibilityLabel("Chatverlauf")
                    }
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        isDraftFocused = false
                        dismissKeyboard()
                    } label: {
                        Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down")
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isDraftFocused {
                        Button {
                            isDraftFocused = false
                            dismissKeyboard()
                        } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                        }
                        .accessibilityLabel("Hide Keyboard")
                    }

                    Button {
                        voice.stopSpeaking()
                        engine.startNewChat(saveCurrent: true)
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(engine.isGenerating || engine.messages.isEmpty)
                    .accessibilityLabel("Neuer Chat")

                    Menu {
                        Picker("Max. Ausgabetokens", selection: $engine.maxNewTokens) {
                            Text("512 tokens").tag(UInt32(512))
                            Text("1,024 tokens").tag(UInt32(1024))
                            Text("2,048 tokens").tag(UInt32(2048))
                            Text("4,096 tokens").tag(UInt32(4096))
                            Text("8,192 tokens").tag(UInt32(8192))
                            Text("16,384 tokens").tag(UInt32(16384))
                        }
                        Divider()
                        Toggle("Denkmodus", isOn: $engine.enableThinking)
                        Toggle("On-Device Tools", isOn: $engine.toolsEnabled)
                        Toggle("Auto-Compact at 85%", isOn: $engine.autoCompactEnabled)
                        Divider()
                        Button {
                            engine.compactHistoryNow()
                        } label: {
                            Label("Verlauf zusammenfassen", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(engine.isGenerating || engine.loadedModelName == nil || engine.messages.count < 4)

                        if !engine.messages.isEmpty {
                            ShareLink(item: engine.currentThreadMarkdown()) {
                                Label("Als Markdown exportieren", systemImage: "square.and.arrow.up")
                            }
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Generation Settings")

                    Button {
                        if voice.isSpeaking {
                            voice.stopSpeaking()
                        } else {
                            voice.autoSpeakEnabled.toggle()
                        }
                    } label: {
                        Image(systemName: voice.isSpeaking ? "speaker.wave.3.fill" : (voice.autoSpeakEnabled ? "speaker.wave.2.fill" : "speaker.slash"))
                            .foregroundStyle(voice.autoSpeakEnabled || voice.isSpeaking ? .blue : .secondary)
                    }
                    .accessibilityLabel("Toggle Voice Output")
                }
            }
            .sheet(isPresented: $showChatHistory) {
                ChatHistorySheet(isPresented: $showChatHistory)
                    .environmentObject(engine)
                    .environmentObject(voice)
            }
            .fileImporter(
                isPresented: $showDocumentPicker,
                allowedContentTypes: [.pdf, .plainText, .utf8PlainText, .sourceCode, .json, .commaSeparatedText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task {
                        let extracted = await Task.detached(priority: .userInitiated) {
                            DocumentExtractor.extract(from: url)
                        }.value
                        await MainActor.run {
                            if let doc = extracted {
                                engine.composerDocument = doc
                            } else {
                                engine.lastError = "Could not extract text from \(url.lastPathComponent)."
                            }
                        }
                    }
                case .failure(let err):
                    engine.lastError = "File pick failed: \(err.localizedDescription)"
                }
            }
            .fullScreenCover(isPresented: $showCamera, onDismiss: {
                if engine.composerImage == nil {
                    engine.resumeExpertCacheAfterUI()
                }
            }) {
                CameraPicker { img in
                    engine.logBreadcrumb("camera_captured \(Int(img.size.width))x\(Int(img.size.height))")
                    engine.composerImage = img
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: showPhotoPicker) { _, presented in
                if !presented && selectedPhotoItem == nil && engine.composerImage == nil {
                    engine.resumeExpertCacheAfterUI()
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem = newItem else { return }
                Task {
                    let downsampled: UIImage? = await Task.detached(priority: .userInitiated) {
                        if let file = try? await newItem.loadTransferable(type: TransferableImageFile.self) {
                            defer { try? FileManager.default.removeItem(at: file.url) }
                            if let img = ImageRgbConverter.downsample(url: file.url, maxSide: 640) {
                                return img
                            }
                        }
                        guard let data = try? await newItem.loadTransferable(type: Data.self) else { return nil }
                        return ImageRgbConverter.downsample(data: data, maxSide: 640)
                    }.value
                    await MainActor.run {
                        if let img = downsampled {
                            engine.logBreadcrumb("photo_picked \(Int(img.size.width))x\(Int(img.size.height))")
                            engine.composerImage = img
                        } else {
                            engine.lastError = "Could not load selected photo."
                            engine.resumeExpertCacheAfterUI()
                        }
                        selectedPhotoItem = nil
                    }
                }
            }
        }
    }

    private var canSendCurrentDraft: Bool {
        engine.loadedModelName != nil && !engine.isGenerating &&
            (!engine.composerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || engine.composerImage != nil || engine.composerDocument != nil)
    }

    private var composerBar: some View {
        HStack(spacing: 9) {
            Menu {
                Button {
                    Task {
                        await engine.suspendExpertCacheForUI()
                        showCamera = true
                    }
                } label: {
                    Label("Foto aufnehmen", systemImage: "camera")
                }
                Button {
                    Task {
                        await engine.suspendExpertCacheForUI()
                        showPhotoPicker = true
                    }
                } label: {
                    Label("Foto auswählen", systemImage: "photo.on.rectangle")
                }
                Divider()
                Button {
                    showDocumentPicker = true
                } label: {
                    Label("PDF oder Text anhängen", systemImage: "doc.badge.plus")
                }
            } label: {
                Image(systemName: (engine.composerImage != nil || engine.composerDocument != nil) ? "paperclip.circle.fill" : "plus.circle")
                    .font(.title3)
                    .foregroundStyle(Color.foldAccent)
            }

            .disabled(engine.loadedModelName == nil || engine.isGenerating)

            Button {
                voice.toggleListening(
                    onTranscript: { partial in
                        engine.composerDraft = partial
                    },
                    onFinal: { finalText in
                        engine.composerDraft = finalText
                        if voice.autoSendAfterDictation && engine.loadedModelName != nil && !engine.isGenerating {
                            sendCurrentDraft()
                        }
                    }
                )
            } label: {
                Image(systemName: voice.isListening ? "mic.circle.fill" : "mic")
                    .font(.title3)
                    .foregroundStyle(voice.isListening ? Color.red : Color.foldAccent)
            }
            .disabled(engine.isGenerating)

            Button { engine.enableThinking.toggle() } label: {
                Image(systemName: "brain.head.profile").font(.title3)
                    .foregroundStyle(engine.enableThinking ? Color.foldAccent : Color.secondary)
                    .padding(6).background(Color.foldAccent.opacity(engine.enableThinking ? 0.14 : 0), in: Circle())
            }.accessibilityLabel("Denkmodus").accessibilityValue(engine.enableThinking ? "An" : "Aus")

            TextField(
                voice.isListening ? "Ich höre zu …" : (engine.loadedModelName == nil ? "Modell laden …" : "Nachricht …"),
                text: $engine.composerDraft,
                axis: .vertical
            )
            .focused($isDraftFocused)
            .textFieldStyle(.plain)
            .lineLimit(1...4)
            .submitLabel(.send)
            .onSubmit {
                if canSendCurrentDraft { sendCurrentDraft() }
            }
            .onKeyPress(keys: [.return]) { press in
                if press.modifiers.contains(.shift) {
                    allowNextNewline = true
                    return .ignored
                }
                if canSendCurrentDraft {
                    sendCurrentDraft()
                }
                return .handled
            }
            .onChange(of: engine.composerDraft) { oldValue, newValue in
                if allowNextNewline {
                    allowNextNewline = false
                    return
                }
                // On-screen iOS/iPadOS keyboards insert "\n" with axis: .vertical; treat a single Return press as Send (keep multi-line pastes).
                if newValue.count == oldValue.count + 1, newValue.hasSuffix("\n") {
                    engine.composerDraft = String(newValue.dropLast())
                    if canSendCurrentDraft {
                        sendCurrentDraft()
                    }
                }
            }

            if engine.isGenerating {
                Button {
                    engine.cancelGeneration()
                    voice.stopSpeaking()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                }
            } else {
                Button {
                    sendCurrentDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(!canSendCurrentDraft)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .modifier(FoldGlass())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)

    }

    private func stripIncompleteToolCall(_ raw: String) -> String {
        var s = ToolRuntime.parseToolCalls(from: raw).cleanedText
        if let start = s.range(of: "<tool_call>") {
            s = String(s[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    private func sendCurrentDraft() {
        isDraftFocused = false
        dismissKeyboard()
        if voice.isListening {
            voice.stopListening(triggerFinal: false)
        }
        isPinnedToBottom = true
        let prompt = engine.composerDraft
        let img = engine.composerImage
        let doc = engine.composerDocument
        engine.composerDraft = ""
        engine.composerImage = nil
        engine.composerDocument = nil
        engine.sendPrompt(prompt, image: img, document: doc, voice: voice)
    }
}

struct ChatHistorySheet: View {
    @EnvironmentObject var engine: EngineManager
    @EnvironmentObject var voice: VoiceManager
    @Binding var isPresented: Bool
    @State private var searchText = ""

    private var filteredThreads: [ChatThread] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return engine.threads }
        return engine.threads.filter { thread in
            if thread.title.lowercased().contains(q) { return true }
            return thread.messages.contains { $0.content.lowercased().contains(q) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredThreads.isEmpty {
                    Text(searchText.isEmpty ? "No saved chats yet. Start a conversation and it saves automatically." : "No matching chats.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredThreads) { thread in
                        Button {
                            voice.stopSpeaking()
                            engine.selectThread(thread)
                            isPresented = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(thread.title)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if thread.id == engine.activeThreadId {
                                            Text("Active")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.foldAccent.opacity(0.15))
                                                .foregroundStyle(Color.foldAccent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Text("\(thread.messages.count) msgs")
                                        Text(thread.updatedAt, style: .relative)
                                        if !thread.compactedSummary.isEmpty {
                                            Text("Compacted")
                                                .foregroundStyle(.purple)
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                engine.deleteThread(thread)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Chats durchsuchen")
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        voice.stopSpeaking()
                        engine.startNewChat(saveCurrent: true)
                        isPresented = false
                    } label: {
                        Label("Neuer Chat", systemImage: "square.and.pencil")
                    }
                }
            }
        }
    }
}
private extension Color {
    static let foldAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.41, green: 0.90, blue: 0.79, alpha: 1)
        : UIColor(red: 0.0, green: 0.40, blue: 0.36, alpha: 1)
    })
}
private struct FoldGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var opaque
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if opaque {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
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
    let insert: (String) -> Void
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 42, weight: .medium)).foregroundStyle(Color.foldAccent.gradient)
                .padding(18).background(Color.foldAccent.opacity(0.09), in: Circle()).accessibilityHidden(true)
            Text("Wie kann ich helfen?").font(.system(.title2, design: .rounded, weight: .bold)).multilineTextAlignment(.center)
            Text("TensorFold  ·  Lokal auf deinem Gerät").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 12)
            suggestion("text.alignleft", "Text zusammenfassen", "Fasse diesen Text in drei Kernpunkten zusammen und nenne offene Fragen:\n")
            suggestion("chevron.left.forwardslash.chevron.right", "Code prüfen", "Prüfe diesen Code auf Fehler und schlage konkrete Korrekturen vor:\n")
            suggestion("lightbulb", "Etwas verstehen", "Erkläre mir anhand eines einfachen Beispiels, wie das funktioniert: ")
        }
        .padding(.top, 22).frame(maxWidth: 450).frame(maxWidth: .infinity)
    }
    private func suggestion(_ icon: String, _ name: String, _ prompt: String) -> some View {
        Button { insert(prompt) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(Color.foldAccent).frame(width: 24)
                Text(name).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .padding(15).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(.plain)
    }
}

private struct SearchControls: View {
    @EnvironmentObject var engine: EngineManager
    @State private var pending: SearchMode = .offline
    @State private var consent = false
    var body: some View {
        HStack {
            Menu {
                ForEach(SearchMode.allCases, id: \.rawValue) { mode in
                    Button {
                        if mode == .offline { engine.searchMode = mode }
                        else { pending = mode; consent = true }
                    } label: {
                        Label(mode.rawValue, systemImage: engine.searchMode == mode ? "checkmark" : "circle")
                    }
                }
            } label: {
                Label(engine.searchMode.rawValue, systemImage: engine.searchMode == .offline ? "lock.fill" : "globe")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 40)
                    .background(Color.foldAccent.opacity(0.10), in: Capsule())
            }.disabled(engine.isGenerating)
            Spacer()
            Text(engine.searchMode == .offline ? "Keine Websuche" : (engine.searchMode == .auto ? "Bei Suchbegriffen · FreeSerp" : "Jede Textfrage · FreeSerp"))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 18)
        .alert("Webzugriff aktivieren?", isPresented: $consent) {
            Button("Abbrechen", role: .cancel) {}
            Button(pending.rawValue + " aktivieren") { engine.searchMode = pending }
        } message: {
            Text("Web sendet jede Textfrage, Auto nur bei Schlüsselwörtern wie „heute“ oder „suche“. Der aktuelle Text geht an FreeSerp, auch bei Diktat oder erneutem Generieren. Einzelne HTTPS-Links öffnet die App direkt. Verlauf und Anhänge bleiben lokal. Keine vertraulichen Angaben eingeben. Die Auswahl gilt bis zum Umschalten oder Neustart.")
        }
    }
}
private struct SourceCards: View {
    let records: [ToolExecutionRecord]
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
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }
            }
        } label: {
            Label("Quellen (\(records.filter { $0.name == "web_search" }.count))", systemImage: "globe").font(.subheadline.bold())
        }.padding(12).background(Color.foldAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }
}
