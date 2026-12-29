import SwiftUI

struct PythonConsoleView: View {
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var runner = LocalPythonRunner()
    @FocusState private var editing: Bool
    @State private var code: String
    @State private var includeAttachment = false
    @State private var validation = ""
    @State private var ran = false
    @State private var startedCode = ""
    private let originalCommand: String?

    init(code: String = "", originalCommand: String? = nil) {
        self.originalCommand = originalCommand
        _code = State(initialValue: code.isEmpty ? "from statistics import mean\n\nwerte = [12, 18, 24]\nprint('Mittelwert', mean(werte))" : code)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Python für KI-Antworten", isOn: $engine.pythonEnabled)
                    .disabled(engine.isGenerating || engine.isTemporary)
            } footer: {
                Text("Das Modell kann für Berechnungen Python-Code vorschlagen. Prüfe den Code und starte ihn selbst. Die Konsole funktioniert auch ohne Modell und PC.")
            }
            Section {
                TextEditor(text: $code)
                    .font(.system(.callout, design: .monospaced))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($editing)
                    .frame(minHeight: 180, maxHeight: 300)
                    .disabled(runner.busy)
                    .accessibilityLabel("Python-Code")
                if let doc = engine.composerDocument {
                    Toggle("Text aus „\(doc.filename)“ als Variable datei", isOn: $includeAttachment)
                        .disabled(runner.busy)
                }
                HStack {
                    if runner.busy {
                        ProgressView().controlSize(.small)
                        Text(runner.executing ? "Python läuft …" : "Python startet …")
                        Spacer()
                        Button("Stoppen", role: .destructive) { runner.stop() }
                    } else {
                        Button(action: run) { Label("Ausführen", systemImage: "play.fill") }
                            .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                        ShareLink(item: code) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Code teilen")
                    }
                }.buttonStyle(.borderless)
            } header: {
                Text("Python 3 · Lokal")
            } footer: {
                Text("Jeder Lauf startet neu. Standardbibliothek, kein Netzwerk oder direkter Gerätezugriff. Nach dem Start hat dein Programm 25 Sekunden. Mit print() gibst du Ergebnisse aus.")
            }
            if !validation.isEmpty {
                Section { Text(validation).foregroundStyle(.orange) }
            }
            if ran && !runner.busy {
                Section("Ausgabe") {
                    if !runner.output.isEmpty {
                        Text(verbatim: runner.output).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    }
                    if !runner.problem.isEmpty {
                        Text(verbatim: runner.problem).foregroundStyle(.red).textSelection(.enabled)
                    } else if runner.output.isEmpty {
                        Text("Erfolgreich ausgeführt. Keine Textausgabe.").foregroundStyle(.secondary)
                    }
                    if !runner.output.isEmpty {
                        if startedCode != code { Text("Ergebnis des letzten Laufs. Der Code wurde seitdem geändert.").font(.caption) }
                        ShareLink(item: runner.output) { Label("Ausgabe teilen", systemImage: "square.and.arrow.up") }
                        if engine.composerDocument == nil {
                            Button(action: attach) { Label("Als Datei an den Chat anhängen", systemImage: "paperclip") }
                        } else {
                            Text("Im Chat ist bereits ein Dokument angehängt. Es bleibt erhalten.").font(.caption)
                        }
                    }
                }
            }
        }
        .background {
            if let page = runner.browser {
                PythonWebHost(page: page).frame(width: 8, height: 8)
                    .allowsHitTesting(false).accessibilityHidden(true).opacity(0.01)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Python").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if editing {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = false } label: { Label("Tastatur ausblenden", systemImage: "keyboard.chevron.compact.down") }
                }
            }
        }
        .onChange(of: phase) { _, value in if value == .background { runner.stop() } }
        .onDisappear { runner.stop() }
    }

    private func run() {
        editing = false
        validation = ""
        guard code.utf8.count <= 64 * 1024 else { validation = "Bitte kürze den Code auf 64 KiB."; return }
        var program = code
        if includeAttachment {
            guard let doc = engine.composerDocument, doc.text.utf8.count <= 512 * 1024 else {
                validation = "Hänge zuerst eine Datei mit maximal 512 KiB Text an."
                return
            }
            let encoded = Data(doc.text.utf8).base64EncodedString()
            program = "import base64\ndatei = base64.b64decode('\(encoded)').decode('utf-8')\n" + code
        }
        startedCode = code
        ran = true
        runner.run(program)
    }

    private func attach() {
        guard engine.composerDocument == nil, !runner.output.isEmpty else { return }
        engine.composerDocument = AttachedDocument(filename: "Python-Ausgabe.txt", text: runner.output,
                                                   pageCount: nil, wasTruncated: false)
        if let originalCommand, engine.composerDraft == originalCommand { engine.composerDraft = "" }
        engine.selectedTab = 2
        dismiss()
    }
}
