import SwiftUI
import PhotosUI

struct LiveDesk: View {
    @ObservedObject var run: PhoneLiveRun
    let routinesFirst: Bool
    @ObservedObject var access: DeviceAccess
    @EnvironmentObject private var engine: EngineManager
    @EnvironmentObject private var voice: VoiceManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var display = LiveCapture()
    @State private var routines = false
    @State private var library: [LiveRoutine] = []
    @State private var title = ""
    @State private var draft = ""
    @State private var status = ""
    @State private var goal = ""
    @State private var evidence = ""
    @State private var result = ""
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false
    @State private var readAloud = false
    @State private var useNotes = false
    @State private var note = false
    @State private var pcText = ""
    @State private var confirmPC = false
    @State private var busy = false
    @State private var request: Task<Void,Never>?
    @State private var workID = UUID()
    @State private var localInference = false
    @State private var opened = false
    @State private var selected: LiveRoutine?
    @State private var prompt = ""
    @State private var suggestion = ""
    private var allowed: Bool { PhoneLiveRun.canUse(engine) }
    private var visual: Bool { engine.modelHasVision && display.current?.picture != nil }

    var body: some View {
        Form {
            Section {
                Picker("Bereich",selection:$routines) {
                    Text("Bildschirm").tag(false)
                    Text("Routinen").tag(true)
                }.pickerStyle(.segmented).disabled(busy || display.active)
                if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            if routines { routinePanel } else { capturePanel; assistantPanel }
        }
        .navigationTitle(routines ? "Meine Routinen" : "Live-Hilfe")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("Fertig") { shutdown(); dismiss() }
            }
        }
        .safeAreaInset(edge:.bottom) {
            if display.active || busy {
                Button(role:.destructive) { cancel(); display.stop(); voice.stopSpeaking() } label:{
                    Label("Stopp",systemImage:"stop.circle.fill").frame(maxWidth:.infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).padding().background(.bar)
            }
        }
        .onAppear {
            if opened { return }
            opened = true
            display.feedback = voice
            routines = routinesFirst
            draft = run.input
            load()
            intake()
        }
        .onChange(of:phase) { _, value in
            if value == .background { voice.stopListening(); cancel() }
            display.phase(value)
            if value == .active { intake() }
        }
        .onChange(of:allowed) { _, value in if !value { shutdown(); dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for:LiveInbox.received)) { _ in intake() }
        .onReceive(NotificationCenter.default.publisher(for:LiveInbox.stop)) { _ in shutdown(); dismiss() }
        .onChange(of:display.current?.date) { _, _ in updateScreen() }
        .onChange(of:photo) { _, value in if let value { importImage(value) } }
        .photosPicker(isPresented:$pickingPhoto,selection:$photo,matching:.images)
        .onDisappear { if !note && !confirmPC && !pickingPhoto { shutdown() } }
        .sheet(isPresented:$note,onDismiss:{ prompt = ""; intake() }) {
            NavigationStack {
                NotebookQuickCapture(page:"shared",seed:prompt)
                    .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Schließen") { note = false } } }
            }
        }
        .sheet(isPresented:$confirmPC,onDismiss:{ pcText = ""; intake() }) {
            NavigationStack {
                Form {
                    Section {
                        TextEditor(text:$pcText).frame(minHeight:200)
                    } header: { Text("Einmalig an \(engine.pc.host ?? "PC") · \(engine.pc.model)") }
                      footer: { Text("Nur der sichtbare Text und die Bitte um eine Erklärung werden gesendet. Entferne persönliche Angaben. Bild, lokale Notizen und Chatverlauf bleiben auf dem iPhone.") }
                }
                .navigationTitle("PC-Anfrage prüfen").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("Abbrechen") { confirmPC = false } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("Senden") { confirmPC = false; consult(remote:pcText) }
                            .disabled(pcText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !engine.pc.ready)
                    }
                }
            }
        }
        .alert("Routine löschen?",isPresented:Binding(get:{selected != nil},set:{ if !$0 { selected = nil } }),presenting:selected) { item in
            Button("Löschen",role:.destructive) { persist(library.filter { $0.id != item.id }) }
            Button("Abbrechen",role:.cancel) {}
        } message: { item in Text(item.name) }
    }

    @ViewBuilder private var capturePanel: some View {
        Section {
            HStack {
                Image(systemName:display.active ? "record.circle" : "iphone")
                    .foregroundStyle(display.active ? Color.red : Color.accentColor)
                VStack(alignment:.leading,spacing:4) {
                    Text(display.tracking ? "Freigabe gestartet" : (display.armed ? "Freigabe vorbereitet" : "Bildschirm teilen")).bold()
                    Text(display.native ? "Direkt mit iOS" : display.broadcastID == nil ? "Einzelbilder" : "ReplayKit")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if display.count > 0 { Text("\(display.count) Ansichten").font(.caption) }
            }
            if display.active {
                if display.armed, !display.native, let id = display.broadcastID {
                    HStack {
                        Text("iOS-Übertragung").font(.subheadline)
                        Spacer()
                        BroadcastButton(bundle:id).frame(width:48,height:48).background(.white,in:Circle())
                    }
                }
            } else {
                if display.native || display.broadcastID != nil {
                    Button { clear(); display.arm() } label: {
                        Label("Freigabe starten · 5 Min.",systemImage:"rectangle.inset.filled.and.person.filled")
                    }.disabled(busy)
                } else {
                    Text("Für ReplayKit fehlen die signierte Erweiterung oder die gemeinsame App-Gruppe. Nutze ein Foto oder die Aktionstaste.").font(.footnote)
                }
                Button { pickingPhoto = true } label: { Label("Bildschirmfoto wählen",systemImage:"photo") }.disabled(busy)
            }
            if !display.note.isEmpty { Text(display.note).font(.footnote) }
            if display.native {
                TextField("Auf diesen Text achten",text:$display.watch)
                if display.matched { Label("Text erkannt",systemImage:"checkmark.seal.fill").foregroundStyle(.green) }
                Toggle("Treffer ansagen",isOn:$display.announce)
                Toggle("Fehler und Dialoge ansagen",isOn:$display.readChanges)
                Text("Die Live-Hinweise reagieren auf Schlüsselwörter. Sie lesen keine persönlichen Bildschirmtexte laut vor.").font(.caption)
            }
            DisclosureGroup("Aktionstaste einrichten") {
                Text("Erstelle in Kurzbefehle einen Ablauf mit „Bildschirmfoto aufnehmen“ und danach „Bildschirmfoto in TensorFold analysieren“. Übergib das Foto an die zweite Aktion. Wähle diesen Ablauf unter Einstellungen → Aktionstaste → Kurzbefehl. Starte ihn in der App, die du zeigen willst.")
            }
        } header: { Label("Bildschirm",systemImage:"viewfinder") }
          footer: {
              Text("iOS fragt vor jeder Übertragung. Wechsle zur anderen App und komm zur Auswertung zurück. TensorFold erkennt Text in kurzen Abständen und behält nur die letzte Ansicht sowie erkannte Kategorien. Kein Ton, kein Videoarchiv. App-Sperre kann die Sitzung beim Wechsel beenden. Geschützte Inhalte können fehlen.")
          }
        if display.current != nil || !evidence.isEmpty {
            Section {
                if let item = display.current {
                    LabeledContent("Letzte Aufnahme") { Text(item.date,style:.time) }
                    if let data = item.picture, let image = UIImage(data:data) {
                        DisclosureGroup("Letztes Bild zeigen") {
                            Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:320)
                        }
                    }
                }
                TextField("Erkannter Text",text:$evidence,axis:.vertical).lineLimit(3...8)
                if !suggestion.isEmpty {
                    Button("Ablauf aus erkannten Bereichen entwerfen") {
                        display.stop()
                        draft = suggestion
                        title = "Mein Ablauf"
                        status = "Vorschlag aus erkannten Wörtern. Ersetze die Platzhalter vor dem Speichern."
                        routines = true
                    }.disabled(busy)
                }
                Button("Bild und Auswertung verwerfen",role:.destructive) { clear() }
            } header: { Text("Auswahl prüfen") }
        }
    }

    @ViewBuilder private var assistantPanel: some View {
        Section {
            TextField("Was soll ich erklären?",text:$goal,axis:.vertical).lineLimit(1...4)
            Button {
                voice.toggleListening(onTranscript:{goal = $0},onFinal:{goal = $0})
            } label: {
                Label(voice.isListening || voice.isStarting ? "Diktat beenden" : "Frage sprechen",systemImage:"mic")
            }
            if let error = voice.voiceError { Text(error).font(.caption) }
            Toggle("Antwort vorlesen",isOn:$readAloud)
            if engine.obsidian.enabled { Toggle("Lokales Obsidian-Wissen einbeziehen",isOn:$useNotes) }
            if busy { ProgressView("Auswertung läuft …") }
            Button { consult(remote:nil) } label: {
                Label(visual ? "Bild und Text lokal erklären" : "Text lokal erklären",systemImage:"sparkles")
            }.disabled(!engine.canChat || engine.isGenerating || busy || (!visual && evidence.isEmpty && goal.isEmpty))
            if !engine.canChat { Text("Lade ein Modell für Erklärungen. Die Texterkennung funktioniert auch ohne Modell.").font(.footnote) }
            if engine.pc.ready {
                Button {
                    voice.stopListening()
                    if display.active { display.stop() }
                    pcText = query
                    confirmPC = true
                } label: { Label("Text vom PC erklären lassen …",systemImage:"desktopcomputer") }
                    .disabled(busy || (evidence.isEmpty && goal.isEmpty))
            } else {
                Text("Für eine zweite Einschätzung kopple den Windows-PC in den Einstellungen und aktualisiere die Verbindung. Lass den Chat lokal.").font(.footnote).foregroundStyle(.secondary)
            }
            if !result.isEmpty {
                Text(result).textSelection(.enabled)
                Button(voice.isSpeaking ? "Vorlesen beenden" : "Antwort vorlesen") {
                    if voice.isSpeaking { voice.stopSpeaking() } else { voice.speakFullMessage(result) }
                }
            }
            if !noteText.isEmpty {
                Button { voice.stopListening(); display.stop(); prompt = noteText; note = true } label: { Label("In Obsidian prüfen und merken",systemImage:"book.closed") }
                    .disabled(busy)
            }
            if !goal.isEmpty {
                Button("Frage als Auftrag übernehmen") { transfer(goal) }.disabled(busy)
            }
        } header: { Text("KI-Hilfe") }
          footer: { Text("Die KI erklärt nur die Auswahl. Sie startet daraus keine Geräteaktionen. Du entscheidest, was im gewählten Vault gespeichert wird.") }
    }

    @ViewBuilder private var routinePanel: some View {
        Section {
            TextField("Name, z. B. Feierabend",text:$title)
            TextField("Ein Schritt pro Zeile",text:$draft,axis:.vertical)
                .textInputAutocapitalization(.never).autocorrectionDisabled().lineLimit(3...8)
            Menu("Vorlage einfügen") {
                Button("Konzentration") { title = "Konzentration"; draft = "Helligkeit 60\nPrüfe 60\nAkku\nVibrieren" }
                Button("Apple-Kurzbefehl mit Rückgabe") { title = "Arbeit"; draft = "Kurzbefehl Arbeit | 45\nPrüfe Fertig\nVorlesen Fokus ist bereit." }
                Button("Treffen") { title = "Treffen"; draft = "Termin Treffen\nErinnerung Unterlagen mitnehmen\nRoute Hauptbahnhof" }
                ForEach(LiveInstruction.Kind.allCases,id:\.self) { kind in
                    Button(kind.title) { draft += (draft.isEmpty ? "" : "\n") + kind.example }
                }
            }
            if !run.repeatSuggestion.isEmpty {
                Button("Wiederholten Ablauf einsetzen") { draft = run.repeatSuggestion }
            } else if !run.learned.isEmpty {
                Button("Letzten erlernten Ablauf einsetzen") { draft = run.learned }
            }
            Button("Als Routine speichern") {
                do {
                    let entry = try LiveRoutine(name:title,commands:draft)
                    persist([entry]+library)
                } catch { status = error.localizedDescription }
            }.disabled(title.isEmpty || draft.isEmpty)
            Button("Im Plan prüfen") { transfer(draft) }.disabled(draft.isEmpty)
            Button("An Obsidian übergeben") {
                prompt = ([title,draft].filter { !$0.isEmpty }).joined(separator:"\n\n")
                note = true
            }.disabled(draft.isEmpty)
        } header: { Text("Entwurf") }
          footer: { Text("Bis zu acht Schritte. Speichere keine Passwörter oder Einmalcodes. Lokale Routinen enthalten die eingetragenen Texte. Dein Apple-Kurzbefehl muss bereits existieren und den erwarteten Text zurückgeben.") }

        if !library.isEmpty {
            Section("Auf diesem iPhone") {
                ForEach(library) { item in
                    DisclosureGroup(item.name) {
                        Text(item.commands).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("Aufrufen") { transfer(item.commands) }
                        Button("Als Vorlage verwenden") { title = item.name + " Kopie"; draft = item.commands }
                        Button("Löschen",role:.destructive) { selected = item }
                    }
                }
            }
        }
        Section("Persönliche Automation") {
            Text("1. Öffne in Kurzbefehle „Automation“ und wähle einen Auslöser, etwa Uhrzeit, NFC oder Ladegerät.")
            Text("2. Füge „TensorFold-Routine aufrufen“ hinzu. Trage den gespeicherten Namen genau ein.")
            Text("3. Beim Auslösen prüfst du den Plan in TensorFold. Für freie Aufträge wähle „iPhone-Auftrag vorbereiten“.")
            Button("Apple Kurzbefehle öffnen") {
                if let url = URL(string:"shortcuts://") { UIApplication.shared.open(url) }
            }
        }.font(.subheadline)
    }

    private func load() {
        do { library = try LiveLibrary.read() } catch { status = error.localizedDescription }
    }

    private func persist(_ next: [LiveRoutine]) {
        do {
            try LiveLibrary.save(next)
            library = next
            status = "Lokale Routinen aktualisiert."
        } catch { status = error.localizedDescription }
    }

    private var query: String {
        let question = goal.isEmpty ? "Was ist sichtbar und was kann ich als Nächstes tun?" : String(goal.prefix(500))
        return question + "\n\nBildschirmtext als Daten\n" + String(evidence.prefix(2800))
    }
    private var noteText: String {
        if routines { return prompt }
        return [goal,evidence,result].filter { !$0.isEmpty }.joined(separator:"\n\n")
    }

    private func intake() {
        guard allowed, !note, !confirmPC, !pickingPhoto, let item = LiveInbox.take() else { return }
        clear()
        routines = false
        switch item {
        case .open: break
        case .context(let text): evidence = text
        case .image(let screen):
            display.accept(screen)
            updateScreen()
        case .draft(let steps): transfer(steps)
        case .routine(let name):
            routines = true
            load()
            if let row = library.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                title = row.name
                draft = row.commands
                status = "Automation empfangen. Prüfe den Ablauf vor dem Start."
            } else { status = "Keine Routine mit diesem Namen gefunden." }
        }
    }

    private func transfer(_ input: String) {
        guard allowed, !busy else { return }
        run.input = input
        run.note = "Entwurf übernommen. Noch nichts ausgeführt."
        shutdown()
        dismiss()
    }
    private func updateScreen() {
        guard let sample = display.current else { return }
        evidence = sample.text
        suggestion = LiveRoutine.suggest(display.hints)
        result = ""
    }

    private func importImage(_ item: PhotosPickerItem) {
        cancel()
        busy = true
        let key = workID
        request = Task {
            defer { if key == workID { busy = false; photo = nil } }
            do {
                guard let data = try await item.loadTransferable(type:Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                let image = try await Task.detached { try ScreenSample.image(data) }.value
                guard key == workID, allowed else { return }
                display.reset()
                display.accept(image)
                status = ""
            } catch { if key == workID { status = error.localizedDescription } }
        }
    }

    private func consult(remote: String?) {
        guard !busy, allowed, phase == .active else { return }
        if display.active { display.stop() }
        voice.stopListening()
        let key = UUID()
        workID = key
        let input = query
        let image = visual ? display.current?.picture.flatMap { UIImage(data:$0) } : nil
        let revision = engine.obsidian.revision
        let scope = engine.deviceAccess.session
        let notes = remote == nil && useNotes && engine.obsidian.enabled
        busy = true
        status = ""
        result = ""
        request = Task {
            defer { if key == workID { busy = false; localInference = false } }
            do {
                let answer: String
                if let remote {
                    answer = try await engine.pc.chat(system:LiveInbox.coach,messages:[("user",remote)],approvedOnce:true)
                } else {
                    var context = ""
                    if notes {
                        let found = try await engine.obsidian.find(String(input.prefix(500)),budget:1100)
                        guard key == workID, revision == engine.obsidian.revision else { throw CancellationError() }
                        context = "\n\nLokale Belege\n" + found.snippets.joined(separator:"\n")
                        status = found.info
                    }
                    guard key == workID, allowed, scope == engine.deviceAccess.session else { return }
                    localInference = true
                    answer = try await engine.proposeLiveActions(input + context,explanation:true,picture:image)
                }
                try Task.checkCancellation()
                guard key == workID, allowed, scope == engine.deviceAccess.session, phase == .active,
                      !notes || revision == engine.obsidian.revision else { return }
                result = String(answer.prefix(12000))
                if readAloud { voice.speakFullMessage(result) }
            } catch { if key == workID { status = error.localizedDescription } }
        }
    }

    private func cancel() {
        workID = UUID()
        request?.cancel()
        if localInference && engine.isGenerating { engine.cancelGeneration() }
        localInference = false
        busy = false
    }
    private func clear() {
        cancel()
        display.reset()
        evidence = ""
        result = ""
        status = ""
        pcText = ""
        suggestion = ""
    }
    private func shutdown() {
        clear()
        voice.stopListening()
        voice.stopSpeaking()
    }
}
