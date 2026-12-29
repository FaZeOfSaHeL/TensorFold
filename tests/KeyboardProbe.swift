import SwiftUI
import UIKit

@main
struct KeyboardProbeApp: App {
    var body: some Scene {
        WindowGroup { KeyboardProbe() }
    }
}

@MainActor
private final class Measurements: ObservableObject {
    weak var button: UIView?
    var endFrame: CGRect?
    var firstY: CGFloat?
    var didFail = false
    let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    var log = ""

    func record(_ message: String) {
        log += "KEYBOARD " + message + "\n"
        try? log.write(to: folder.appendingPathComponent("probe.log"), atomically: true, encoding: .utf8)
    }

    func capture(_ stage: String, visible: Bool) async {
        // Wait for UIKit's final keyboard frame, including the prediction bar.
        for _ in 0..<80 {
            if let window = button?.window, let frame = endFrame {
                let top = window.convert(frame, from: window.screen.coordinateSpace).minY
                if visible ? top < window.bounds.height - 120 : top >= window.bounds.height - 2 { break }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: 750_000_000)
        guard let view = button, let window = view.window else {
            didFail = true
            record("FAIL missing send control")
            return
        }
        window.layoutIfNeeded()
        let rect = view.convert(view.bounds, to: window)
        let height = window.bounds.height
        let guide = window.keyboardLayoutGuide.layoutFrame
        let frameY = endFrame.map { window.convert($0, from: window.screen.coordinateSpace).minY }
        let top = min(height, frameY ?? guide.minY)
        let gap = top - rect.maxY
        let moved = rect.maxY - (firstY ?? rect.maxY)
        if stage == "single" { firstY = rect.maxY }
        var ok = rect.height >= 39 && rect.minY > window.safeAreaInsets.top && gap >= -1
        if visible {
            ok = ok && top < height - 120 && gap <= 75 && abs(moved) <= 24
        } else {
            ok = ok && top >= height - window.safeAreaInsets.bottom - 2 && moved > 80
                && rect.maxY <= height && gap < 170
        }
        didFail = didFail || !ok
        let geometry = "screen=\(height) frame=\(frameY ?? -1) guide=\(guide.minY) send=\(rect.minY)...\(rect.maxY)"
        record("\(stage) \(ok ? "PASS" : "FAIL") \(geometry) gap=\(gap) movement=\(moved)")
        // Keep this exact layout on screen until the host finishes its screenshot.
        // On a freshly booted runner the first simctl screenshot may take a minute.
        for _ in 0..<1200 {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(stage + ".ack").path) { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        didFail = true
        record("FAIL screenshot timeout")
    }
}

private struct SendMarker: UIViewRepresentable {
    let measurements: Measurements
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        measurements.button = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) { measurements.button = uiView }
}

private struct KeyboardProbe: View {
    @State private var draft = "Test"
    @FocusState private var focused: Bool
    @StateObject private var measurements = Measurements()
    @StateObject private var python = LocalPythonRunner()
    @StateObject private var book = NotebookBridge()
    @State private var testNotebook = false
    @State private var didRequest = false

    private var panel: some View {
        ChatInputPanel(placeholder: "Nachricht schreiben …", text: $draft, focus: $focused,
                       disabled: false, onCommandReturn: { false },
                       controls: HStack {
                           Spacer()
                           Button(action: {}) {
                               Image(systemName: "arrow.up.circle.fill").font(.title)
                           }
                           .frame(width: 40, height: 40)
                           .background(SendMarker(measurements: measurements))
                       })
    }

    var body: some View {
        TabView(selection: .constant(2)) {
            Text("Einstellungen").tabItem { Label("Einstellungen", systemImage: "gear") }.tag(0)
            Text("Modelle").tabItem { Label("Modelle", systemImage: "cube") }.tag(1)
            NavigationStack {
                VStack(spacing: 0) {
                    ScrollView { Text("Lokaler Test ohne Modell").padding() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .modifier(ChatKeyboardLayout(focused: focused, isDualPane: false, composer: panel))
                .navigationTitle("TensorFold")
                .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label("Chat", systemImage: "message") }.tag(2)
        }
        .background {
            if let page = python.browser {
                PythonWebHost(page: page).frame(width: 8, height: 8).allowsHitTesting(false).opacity(0.01)
            }
        }
        .overlay {
            if testNotebook {
                NotebookBrowser(bridge: book, capture: false) { id, action, _ in
                    guard action == "list" else { book.reply(id, error: "unsupported"); return }
                    didRequest = true
                    let row: [String: Any] = ["path": "Wiki/projects/Beispiel.md",
                        "text": "---\ntitle: Lokale Testnotiz\ntype: project\nstatus: active\nconfidence: mixed\n---\n# Test\n- [ ] Quellen prüfen",
                        "mtime": 1700000000000.0, "stamp": "example", "truncated": false]
                    book.reply(id, ["vault":"Test-Vault", "rows":[row], "skipped":0, "prefs":""] as [String: Any])
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) {
            measurements.endFrame = $0.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        }
        .task {
            measurements.record("START")
            try? await Task.sleep(nanoseconds: 900_000_000)
            focused = true
            await measurements.capture("single", visible: true)
            draft = (1...6).map { "Testzeile " + String($0) }.joined(separator: "\n")
            await measurements.capture("multi", visible: true)
            focused = false
            await measurements.capture("dismissed", visible: false)
            python.run("from statistics import mean\nprint('Ergebnis', mean([12,18,24]))\n6*7")
            for _ in 0..<1260 {
                if !python.busy { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if python.problem.isEmpty && python.output.contains("Ergebnis 18") && python.output.contains("42") {
                measurements.record("PYTHON PASS Mittelwert 18 und Produkt 42")
            } else {
                measurements.didFail = true
                measurements.record("PYTHON FAIL \(python.problem.prefix(900)) \(python.output.prefix(120))")
            }
            testNotebook = true
            var displayed = false
            for _ in 0..<550 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if didRequest, let web = book.web, web.isLoading == false,
                   let value = try? await web.evaluateJavaScript("document.querySelector('#notebook')?.getBoundingClientRect().height>300&&typeof window.tfReceive==='function'"),
                   value as? Bool == true { displayed = true; break }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !displayed { measurements.didFail = true }
            measurements.record(displayed ? "NOTEBOOK PASS" : "NOTEBOOK FAIL")
            for _ in 0..<1200 {
                if FileManager.default.fileExists(atPath: measurements.folder.appendingPathComponent("NOTEBOOK.ack").path) { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            measurements.record(measurements.didFail ? "RESULT FAIL" : "RESULT PASS")
        }
    }
}
