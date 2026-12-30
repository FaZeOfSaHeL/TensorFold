import SwiftUI

struct PhoneLiveView: View {
    let seed: String
    @ObservedObject var access: DeviceAccess
    @EnvironmentObject private var engine: EngineManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var activity
    @StateObject private var run = PhoneLiveRun()
    @EnvironmentObject private var voice: VoiceManager
    @State private var desk = false
    @State private var showRoutines = false
    @AppStorage("tf.pendingLive") private var intake = false
    @State private var initialized = false
    @FocusState private var typing: Bool

    private var allowed: Bool { PhoneLiveRun.canUse(engine) }
    private var draft: Bool { run.phase == .draft || run.phase == .planning }
    private var pending: Bool { run.phase == .planning || run.phase == .running }
    private var ready: Bool { run.phase == .ready || run.phase == .failed }
    private var valid: Bool { !run.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if allowed {
                summary
                if draft { editor }
                else { timeline }
            } else { blocked }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("iPhone Live")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Schließen") { run.stop(engine); dismiss() }
            }
            if typing {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { typing = false }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if allowed { controls } }
        .interactiveDismissDisabled(pending || run.phase == .dialog)
        .sheet(item: $run.sheet, onDismiss: { run.dismissed() }) { step in
            LiveSystemSheet(step: step, finish: run.dialogResult).ignoresSafeArea()
        }
        .onAppear {
            if !initialized { run.input = seed; initialized = true }
            receive()
        }
        .onChange(of: intake) { _, flag in if flag { receive() } }
        .onReceive(NotificationCenter.default.publisher(for:LiveInbox.stop)) { _ in
            run.stop(engine)
            voice.stopListening()
            voice.stopSpeaking()
            desk = false
        }
        .onOpenURL { url in if allowed { run.returned(url) } }
        .sheet(isPresented:$desk) {
            NavigationStack { LiveDesk(run:run, routinesFirst:showRoutines, access:access) }
        }
        .onChange(of: activity) { _, phase in if phase == .background { run.background(engine) } }
        .onChange(of: allowed) { _, active in if !active { run.stop(engine) } }
        .onDisappear {
            if run.sheet == nil && !desk { run.stop(engine); voice.stopListening(); voice.stopSpeaking() }
        }
    }

    private func receive() {
        guard intake, !desk else { return }
        if run.phase == .finished || run.phase == .stopped { run.edit(engine) }
        guard allowed, draft, !pending else {
            LiveInbox.clear()
            if allowed { run.note = "Beende den aktiven Auftrag vor einer neuen Übergabe." }
            return
        }
        voice.stopListening()
        showRoutines = false
        desk = true
    }

    private var blocked: some View {
        ContentUnavailableView {
            Label("Live-Modus pausiert", systemImage: "lock.iphone")
        } description: {
            Text("Verwende einen normalen, lokalen Chat. Aktiviere unter Gerätezugriff „Nachfragen“ oder „Alle iOS-Freigaben“ sowie „Lokale Werkzeuge“.")
        } actions: {
            Button("Zurück") { dismiss() }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                if pending { ProgressView().tint(Color.accentColor) }
                else { Image(systemName: "hand.tap.fill").foregroundStyle(Color.accentColor) }
                Text(draft ? "Auf diesem iPhone" : "\(run.index) von \(run.steps.count) Schritten")
                    .font(.subheadline.bold())
                Spacer()
                if !draft && run.phase != .finished && run.phase != .stopped {
                    Button(role: .destructive) { run.stop(engine) } label: {
                        Label("Stopp", systemImage: "stop.fill").font(.subheadline.bold())
                    }.buttonStyle(.bordered)
                }
            }
            if !draft { ProgressView(value: Double(run.index), total: Double(max(1,run.steps.count))) }
            if !run.note.isEmpty {
                Text(run.note).font(.footnote).foregroundStyle(run.phase == .failed ? Color.orange : Color.secondary)
                    .accessibilityLabel("Status. " + run.note)
            }
        }
        .padding(.horizontal).padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private var editor: some View {
        Form {
            Section {
                Button {
                    typing = false
                    voice.stopListening()
                    showRoutines = false
                    desk = true
                } label: { Label("Bildschirm & Live-Hilfe",systemImage:"viewfinder") }
                Button {
                    typing = false
                    voice.stopListening()
                    showRoutines = true
                    desk = true
                } label: { Label("Routinen & Automationen",systemImage:"repeat") }
            }
            Section {
                TextField("Was soll ich auf dem iPhone tun?", text: $run.input, axis: .vertical)
                    .focused($typing).lineLimit(3...7).autocorrectionDisabled().textInputAutocapitalization(.never)
                Button {
                    typing = false
                    voice.toggleListening(onTranscript:{ run.input = $0 },onFinal:{ run.input = $0 })
                } label: {
                    Label(voice.isListening || voice.isStarting ? "Diktat beenden" : "Auftrag sprechen",systemImage:voice.isListening ? "stop.circle" : "mic")
                }
                if let issue = voice.voiceError { Text(issue).font(.footnote).foregroundStyle(.orange) }
                Menu {
                    ForEach(LiveInstruction.Kind.allCases,id:\.self) { kind in
                        Button {
                            run.input += (run.input.isEmpty ? "" : "\n") + kind.example
                            run.note = ""
                        } label: { Label(kind.title,systemImage:kind.icon) }
                    }
                } label: { Label("Aktion hinzufügen", systemImage: "plus.circle") }
            } header: { Text("Dein Auftrag") } footer: {
                Text("Beschreibe dein Ziel für die lokale KI oder schreibe pro Zeile eine Aktion. Beim Planen wird noch nichts ausgeführt.")
            }
            Section {
                example("Webseite live durchsuchen", "globe", "Web https://www.apple.com/de/\nFinde iPhone\nScrolle runter")
                example("Termin und Anfahrt", "calendar", "Termin Treffen am Hauptbahnhof\nRoute Berlin Hauptbahnhof")
                example("Kurzbefehl starten", "square.stack.3d.up", "Kurzbefehl Feierabend")
                example("Routine mit Ergebniskontrolle", "checkmark.seal", "Kurzbefehl Arbeit | 45\nPrüfe Fertig\nAkku")
            } header: { Text("Vorlagen") } footer: {
                Text("Eine Vorlage ersetzt den Text hier. Trage bei Kurzbefehlen den genauen Namen aus der App „Kurzbefehle“ ein. Optional kannst du mit | eine Texteingabe anhängen.")
            }
            Section {
                Toggle("Einfache Folgeschritte automatisch",isOn:$run.automatic)
                Toggle("Abläufe in dieser Sitzung lernen",isOn:$run.learn)
                    .onChange(of:run.learn) { _, active in if !active { run.forget() } }
                DisclosureGroup("Welche Schritte sind möglich?") {
                    ForEach(LiveInstruction.Kind.allCases,id:\.self) { kind in
                        VStack(alignment:.leading,spacing:4) {
                            Label(kind.title,systemImage:kind.icon)
                            Text(kind.example).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    Text("Für Termin und Erinnerung optional Datum und Uhrzeit anhängen, etwa | 2027-01-15 14:30.")
                        .font(.footnote)
                }
            } footer: {
                Text("Automatisch laufen nur Finden, Scrollen, Akkustand, Warten und Ergebnisprüfung. Andere Schritte bestätigst du einzeln. Lernen merkt sich erledigte Abläufe bis zum Schließen. Routinen speicherst du selbst.")
            }
        }.disabled(pending)
    }
    private func example(_ title: String, _ symbol: String, _ text: String) -> some View {
        Button {
            run.input = text
            typing = false
            run.note = ""
        } label: { Label(title, systemImage: symbol) }
    }

    private var timeline: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 12) {
                    if let browser = run.browser {
                        LivePageCard(browser: browser).id("page")
                    }
                    ForEach(run.steps) { item in
                        stepCard(item).id(item.id)
                    }
                    Text("Stopp hält die nächsten Schritte an. Bereits übergebene Kurzbefehle oder versandte Inhalte lassen sich hier nicht zurückholen.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }
            .onChange(of: run.index) { _, value in
                withAnimation {
                    if run.browser != nil && (run.current?.kind.onPage ?? true) { reader.scrollTo("page", anchor: .top) }
                    else { reader.scrollTo(value, anchor: .center) }
                }
            }
            .onChange(of: run.browser != nil) { _, visible in
                if visible { withAnimation { reader.scrollTo("page",anchor:.top) } }
            }
        }
    }
    private func stepCard(_ item: LiveInstruction) -> some View {
        let focused = run.index == item.id && run.phase != .stopped
        let result = run.results[item.id]
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: result == nil ? item.kind.icon : (result?.contains("Ergebnis unbekannt") == true ? "questionmark.circle" : "checkmark.circle.fill"))
                .font(.title3).foregroundStyle(result != nil || focused ? Color.accentColor : Color.secondary)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(item.id + 1). \(item.kind.title)").font(.headline)
                if !item.value.isEmpty { Text(item.value).textSelection(.enabled) }
                if !item.extra.isEmpty { Text(item.extra).font(.subheadline).textSelection(.enabled) }
                if let result { Text(result).font(.caption.bold()).foregroundStyle(Color.accentColor) }
                else if focused { Text(hint(item)).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }.padding().background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).stroke(focused ? Color.accentColor : Color.clear,lineWidth:1.5))
    }

    private func hint(_ item: LiveInstruction) -> String {
        switch item.kind {
        case .web: return "Öffnet diese Seite online in einer eigenen Webansicht. Anmeldungen und andere Domains sind nicht Teil des Ablaufs."
        case .suche: return "Übermittelt den angezeigten Suchtext an DuckDuckGo."
        case .kurzbefehl: return "Kann weitere Apps steuern und Daten weitergeben. Prüfe den Kurzbefehl vor dem Start. Die TensorFold-App-Sperre kann beim Wechsel die Rückgabe unterbrechen."
        case .nachricht,.mail: return "Du wählst Empfänger und Versand im iOS-Dialog."
        case .termin: return "Prüfe Datum und Uhrzeit im Kalenderdialog und tippe dort auf Hinzufügen."
        case .erinnerung: return "Schreibt in deine Standardliste in Erinnerungen."
        case .licht: return "Die hier eingeschaltete Taschenlampe geht beim Verlassen aus."
        case .kopiere: return "Ersetzt den Inhalt der Zwischenablage auf diesem iPhone."
        case .karte,.route: return "Übergibt diesen Ort an Karten. Kehre danach zu TensorFold zurück."
        default: return "Dieser Schritt läuft erst nach deiner Freigabe."
        }
    }
    private var controls: some View {
        VStack(spacing: 8) {
            if pending {
                Button("Stopp", role:.destructive) { run.stop(engine) }.buttonStyle(.bordered)
            } else if draft {
                if !engine.canChat { Text("Ohne geladenes Modell kannst du die Vorlagen direkt nutzen.").font(.caption) }
                HStack {
                    Button("Schritte prüfen") { typing = false; voice.stopListening(); run.prepare(engine,model:false) }
                        .buttonStyle(.bordered).disabled(!valid || engine.isGenerating)
                    Button("Mit KI planen") { typing = false; voice.stopListening(); run.prepare(engine,model:true) }
                        .buttonStyle(.borderedProminent).disabled(!valid || !engine.canChat || engine.isGenerating)
                }
            } else if ready, let action = run.current {
                HStack {
                    Button("Bearbeiten") { run.edit(engine) }.buttonStyle(.bordered)
                    Button { run.advance(engine) } label: {
                        Text(action.kind.title).font(.subheadline.bold()).multilineTextAlignment(.center)
                    }.buttonStyle(.borderedProminent)
                }
            } else if run.phase == .handoff {
                Button("Ohne Bestätigung weiter") { run.resume() }
                    .buttonStyle(.borderedProminent).disabled(!run.mayResume)
            } else if run.phase != .dialog {
                if run.phase == .finished {
                    Button(run.repeatSuggestion.isEmpty ? "Als Routine übernehmen" : "Wiederholt · Routine vorgeschlagen") {
                        run.input = run.steps.map(\.line).joined(separator:"\n")
                        run.edit(engine)
                        showRoutines = true
                        desk = true
                    }.buttonStyle(.bordered)
                }
                Button("Neuer Auftrag") { run.edit(engine); run.input = "" }.buttonStyle(.borderedProminent)
            }
        }.controlSize(.large).frame(maxWidth:.infinity).padding(.horizontal).padding(.vertical,10)
            .background(.regularMaterial)
            .disabled(activity != .active)
    }
}

private struct LivePageCard: View {
    @ObservedObject var browser: LiveBrowser
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Label(browser.location,systemImage:"globe").lineLimit(1)
                Spacer()
                if browser.loading { ProgressView() }
            }.font(.caption.bold()).padding(10)
            LiveWebSurface(browser:browser).id(ObjectIdentifier(browser)).frame(height:330)
        }.background(Color(uiColor:.secondarySystemGroupedBackground)).clipShape(RoundedRectangle(cornerRadius:18))
    }
}
