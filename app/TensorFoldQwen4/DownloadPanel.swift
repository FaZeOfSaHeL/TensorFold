import Foundation
import SwiftUI

/// Kept outside the scrolling model list so that the live transfer stays visible in chat, too.
struct DownloadStrip: View {
    @EnvironmentObject private var engine: EngineManager
    @State private var expanded = false
    @State private var showResult = false

    var body: some View {
        Group {
            if engine.selectedTab != 0 && (engine.isDownloading || showResult) && engine.downloadTelemetry.phase != "idle" {
                VStack(spacing: 0) {
                    if engine.isDownloading {
                        DownloadPanel(compact: !expanded, toggle: { expanded.toggle() })
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: DownloadLabels.icon(engine.downloadTelemetry.phase))
                                .foregroundStyle(DownloadLabels.tint(engine.downloadTelemetry.phase))
                            Text(engine.downloadStatus)
                                .font(.caption.weight(.medium))
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { showResult = false } label: {
                                Image(systemName: "xmark").frame(width: 40, height: 40)
                            }.accessibilityLabel("Hinweis schließen")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(.regularMaterial)
                .overlay(alignment: .bottom) { Divider() }
            }
        }
        .task(id: engine.isDownloading) {
            expanded = false
            if engine.isDownloading {
                showResult = true
            } else if showResult {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { showResult = false }
            }
        }
    }
}

private enum DownloadLabels {
    static func icon(_ phase: String) -> String {
        switch phase {
        case "completed": return "checkmark.circle.fill"
        case "failed": return "exclamationmark.triangle.fill"
        case "paused": return "pause.circle.fill"
        case "retrying": return "arrow.clockwise.circle.fill"
        default: return "arrow.down.circle.fill"
        }
    }

    static func tint(_ phase: String) -> Color {
        switch phase {
        case "completed": return .green
        case "failed", "paused", "retrying": return .orange
        default: return .foldAccent
        }
    }

    static func bytes(_ n: Int64) -> String {
        if n <= 0 { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func eta(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        if seconds > 604800 { return "über 7 Tage" }
        if seconds < 60 { return "ca. \(Int(ceil(seconds))) s" }
        let minutes = Int(ceil(seconds / 60))
        if minutes < 60 { return "ca. \(minutes) Min." }
        if minutes >= 1440 { return "ca. \(Int(ceil(seconds / 86400))) Tage" }
        let rest = minutes % 60
        return "ca. \(minutes / 60) Std." + (rest == 0 ? "" : " \(rest) Min.")
    }
}

struct DownloadPanel: View {
    @EnvironmentObject private var engine: EngineManager
    let compact: Bool
    let toggle: (() -> Void)?
    @State private var confirmStop = false

    init(compact: Bool = false, toggle: (() -> Void)? = nil) {
        self.compact = compact
        self.toggle = toggle
    }

    private var fraction: Double? {
        guard let total = engine.downloadTelemetry.total, total > 0 else { return nil }
        return engine.downloadTelemetry.fraction
    }

    private var amount: String {
        let t = engine.downloadTelemetry
        let received = DownloadLabels.bytes(t.bytes)
        if let total = t.total, total > 0 { return received + " / " + DownloadLabels.bytes(total) }
        return t.bytes > 0 ? received + " geladen" : "Größe wird ermittelt …"
    }

    private var currentFile: String {
        let t = engine.downloadTelemetry
        guard !t.file.isEmpty else { return engine.downloadStatus }
        if t.count > 0 && t.index > 0 { return "\(t.index)/\(t.count) · \(t.file)" }
        return t.file
    }

    var body: some View {
        let t = engine.downloadTelemetry
        VStack(alignment: .leading, spacing: compact ? 3 : 8) {
            HStack(spacing: 8) {
                if let toggle {
                    Button(action: toggle) {
                        heading
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(compact ? "Download-Details einblenden" : "Download-Details ausblenden")
                } else {
                    heading
                }
                if engine.isDownloading && t.phase != "paused" {
                    Button { confirmStop = true } label: {
                        Image(systemName: "pause.circle")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Download pausieren")
                    .confirmationDialog("Download stoppen?", isPresented: $confirmStop, titleVisibility: .visible) {
                        Button("Download stoppen", role: .destructive) {
                            if engine.isDownloading { engine.cancelDownload() }
                        }
                        Button("Weiterladen", role: .cancel) {}
                    } message: {
                        Text("Bereits geladene Daten bleiben erhalten. Zum Fortsetzen dasselbe Modell erneut herunterladen.")
                    }
                }
            }
            if engine.isDownloading || (t.bytes > 0 && t.phase != "completed") {
                if let fraction {
                    ProgressView(value: fraction)
                        .tint(DownloadLabels.tint(t.phase))
                        .accessibilityLabel("Fortschritt des Modellpakets")
                }
                if engine.isDownloading {
                    TimelineView(.periodic(from: .now, by: 3)) { tick in
                        metrics(now: tick.date)
                    }
                } else {
                    Text(amount).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if !compact {
                if engine.isDownloading && !t.file.isEmpty {
                    Text(currentFile)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !engine.downloadStatus.isEmpty {
                    Text(engine.downloadStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if t.phase == "failed", let error = engine.lastError, !engine.downloadStatus.contains(error) {
                    Text(error).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, toggle == nil ? 6 : 0)
        .onChange(of: t.id) { _, _ in confirmStop = false }
    }

    private var heading: some View {
        let t = engine.downloadTelemetry
        let title = t.model.isEmpty ? (t.source == "lan" ? "WLAN-Download" : "Hugging Face") : t.model
        return HStack(spacing: 8) {
            if engine.isDownloading && fraction == nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: DownloadLabels.icon(t.phase))
                    .foregroundStyle(DownloadLabels.tint(t.phase))
                    .font(.title3)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.subheadline.bold()).lineLimit(1).truncationMode(.middle)
                if compact {
                    Text(verbatim: t.phase == "downloading" ? currentFile : engine.downloadStatus)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let fraction {
                Text(fraction, format: .percent.precision(.fractionLength(1)))
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(DownloadLabels.tint(t.phase))
                    .fixedSize()
            }
            if toggle != nil {
                Image(systemName: compact ? "chevron.down" : "chevron.up")
                    .font(.caption2.bold()).foregroundStyle(.secondary)
            }
        }.contentShape(Rectangle())
    }

    private func metrics(now: Date) -> some View {
        let t = engine.downloadTelemetry
        let idle = now.timeIntervalSince(t.lastActivity)
        var details = ""
        if t.phase == "downloading" {
            if idle > 8 {
                details = "Warte auf Daten"
            } else if t.speed.isFinite && t.speed > 0 && t.speed < 1e15 {
                details = DownloadLabels.bytes(max(1, Int64(t.speed))) + "/s"
                if let eta = DownloadLabels.eta(t.eta) { details += " · " + eta }
            } else {
                details = "Tempo wird ermittelt …"
            }
        }
        return ViewThatFits(in: .horizontal) {
            Text(details.isEmpty ? amount : amount + " · " + details)
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(amount)
                if !details.isEmpty { Text(details) }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
