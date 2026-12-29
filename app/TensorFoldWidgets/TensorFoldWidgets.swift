import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TensorFoldWidgets: WidgetBundle {
    var body: some Widget {
        FoldLauncher()
        FoldCapture()
        FoldProgress()
    }
}

// This widget has no shared container and needs no access to the user's files.
private struct LauncherEntry: TimelineEntry {
    let date: Date
}

private struct LauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry { LauncherEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

private struct FoldLauncher: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TensorFoldLauncher", provider: LauncherProvider()) { _ in
            LauncherView()
                .widgetURL(FoldDestination.chat.url)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.03, green: 0.12, blue: 0.17),
                                            Color(red: 0.04, green: 0.29, blue: 0.27)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("Schnellzugriff")
        .description("Öffne TensorFold direkt im Chat oder wähle einen Bereich.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

private struct FoldSymbol: View {
    let size: CGFloat
    var body: some View {
        Image("FoldMark")
            .resizable().scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct FoldCapture: Widget {
    let kind = "TensorFoldCapture"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LauncherProvider()) { _ in
            Label("Notiz", systemImage: "square.and.pencil")
                .widgetURL(FoldDestination.capture.url)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Gedanken erfassen")
        .description("Öffne nach dem Entsperren direkt den Eingang deines Vaults.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular, .systemSmall])
    }
}

private struct LauncherView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "bubble.left.and.text.bubble.right.fill").font(.title3)
            }.accessibilityLabel("TensorFold öffnen")
        case .accessoryInline:
            Label("TensorFold", systemImage: "bubble.left.fill")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                Label("TensorFold", systemImage: "bubble.left.fill").font(.headline)
                Text("Chat öffnen").font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            HStack(spacing: 16) {
                Link(destination: FoldDestination.chat.url) { mainLink }
                Divider().overlay(Color.white.opacity(0.25))
                VStack(spacing: 6) {
                    shortcut(.models, "Modelle", "square.stack.3d.up")
                    shortcut(.capture, "Notiz", "square.and.pencil")
                    shortcut(.settings, "Einstellungen", "gearshape")
                }
                .frame(maxWidth: .infinity)
            }.foregroundStyle(.white)
        default:
            mainLink.foregroundStyle(.white)
        }
    }

    private var mainLink: some View {
        VStack(alignment: .leading, spacing: 4) {
            FoldSymbol(size: 38)
            Spacer(minLength: 4)
            Text("TensorFold").font(.headline).lineLimit(1).minimumScaleFactor(0.78)
            Label("Chat öffnen", systemImage: "arrow.up.right")
                .font(.subheadline).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(Color.mint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func shortcut(_ route: FoldDestination, _ name: String, _ symbol: String) -> some View {
        Link(destination: route.url) {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(Color.mint)
                Text(name).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.caption.weight(.semibold))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
        }
    }
}

private extension FoldActivity.Phase {
    var title: String {
        switch self {
        case .preparing: return "Wird verarbeitet"
        case .composing: return "Antwort entsteht"
        case .approval: return "Bestätigung nötig"
        case .ended: return "Beendet"
        }
    }

    var symbol: String {
        switch self {
        case .preparing: return "hourglass"
        case .composing: return "text.alignleft"
        case .approval: return "hand.raised.fill"
        case .ended: return "stop.circle"
        }
    }
}

private struct FoldProgress: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FoldActivity.self) { context in
            HStack(spacing: 14) {
                FoldSymbol(size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("TensorFold").font(.headline)
                    Text(context.isStale ? "Status prüfen" : context.state.phase.title)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if context.isStale {
                    Image(systemName: "arrow.up.right")
                } else {
                    Text(context.attributes.started, style: .timer)
                        .font(.headline.monospacedDigit()).multilineTextAlignment(.trailing)
                        .frame(width: 76)
                }
            }
            .padding()
            .widgetURL(FoldDestination.chat.url)
            .activitySystemActionForegroundColor(.mint)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("TensorFold", systemImage: "bubble.left.fill")
                        .font(.headline).foregroundStyle(Color.mint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        Text(context.attributes.started, style: .timer)
                            .monospacedDigit().multilineTextAlignment(.trailing)
                            .frame(width: 76)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.isStale ? "Status in der App prüfen" : context.state.phase.title)
                            .font(.subheadline)
                        Spacer()
                        Link(destination: FoldDestination.chat.url) {
                            Label("Öffnen", systemImage: "arrow.up.right")
                                .font(.caption.bold()).foregroundStyle(Color.mint)
                        }
                    }.padding(.top, 5)
                }
            } compactLeading: {
                Image(systemName: "bubble.left.fill").foregroundStyle(Color.mint)
            } compactTrailing: {
                Image(systemName: context.isStale ? "pause.fill" : context.state.phase.symbol)
                    .foregroundStyle(context.isStale ? Color.secondary : Color.mint)
                    .accessibilityLabel(context.isStale ? "Status prüfen" : context.state.phase.title)
            } minimal: {
                Image(systemName: context.isStale ? "pause.fill" : "bubble.left.fill")
                    .foregroundStyle(Color.mint)
            }
            .widgetURL(FoldDestination.chat.url)
            .keylineTint(Color.mint)
        }
    }
}
