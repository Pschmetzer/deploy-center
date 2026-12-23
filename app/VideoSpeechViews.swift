// Deploy Center — the speech panel of the video editor: the button in its toolbar and what it opens beside the preview.

import SwiftUI
@preconcurrency import Speech

/// The running recognition, kept while the panel is closed.
@MainActor final class SpeechJob: ObservableObject {
    nonisolated static let languageKey = "videoSpeechLanguage"
    @Published var progress: Double?
    private var task: Task<Void, Never>?

    func cancel() { task?.cancel() }

    /// Asks for the permission here, on the click, and before anything is sent to Apple.
    func start(_ p: VideoProject, language: String) {
        guard task == nil else { return }
        progress = 0
        task = Task {
            defer { progress = nil; task = nil }
            guard await SpeechRecognition.allowed() else {
                p.note = L("Speech recognition is not allowed. System Settings → Privacy & Security → Speech Recognition.", "Die Spracherkennung ist nicht erlaubt. Systemeinstellungen → Datenschutz & Sicherheit → Spracherkennung."); return
            }
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
                p.note = L("Speech recognition is not available for this language.", "Für diese Sprache gibt es keine Spracherkennung."); return
            }
            let onDevice = recognizer.supportsOnDeviceRecognition
            if !onDevice {
                let a = NSAlert()
                a.messageText = L("Send the sound to Apple?", "Den Ton an Apple senden?")
                a.informativeText = L("This Mac cannot recognise this language by itself. The sound of the cut goes to Apple's servers for it.", "Dieser Mac kann diese Sprache nicht selbst erkennen. Der Ton des Schnitts geht dafür an Apples Server.")
                a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Send", "Senden"))
                guard a.runModal() == .alertSecondButtonReturn else { return }
            }
            await p.makeSubtitles(recognizer, onDevice: onDevice) { progress = $0 }
        }
    }
}

/// The toolbar button and the panel it opens at the side of the editor.
struct SpeechPanel: ViewModifier {
    @ObservedObject var p: VideoProject
    @StateObject private var job = SpeechJob()
    @State private var open = false

    func body(content: Content) -> some View {
        content
            .toolbar { Button(L("Subtitles", "Untertitel")) { open.toggle() }.help(L("Subtitles from what is said in the cut", "Untertitel aus dem, was im Schnitt gesagt wird")) }
            .onReceive(SubtitleJump.shared.$wish) { if $0?.project == ObjectIdentifier(p) { open = true } }
            .inspector(isPresented: $open) { SpeechPanelView(p: p, job: job).inspectorColumnWidth(min: 260, ideal: 320, max: 460) }
    }
}

private struct SpeechPanelView: View {
    @ObservedObject var p: VideoProject
    @ObservedObject var job: SpeechJob
    @AppStorage(SpeechJob.languageKey) private var language = isGerman ? "de-DE" : "en-US"
    @State private var languages: [String] = []
    @State private var tab = PanelTab.subtitles
    /// The row of a line just added: its text field takes the keys.
    @State private var fresh: String?
    private enum PanelTab { case subtitles, transcript, tidy }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("Show", "Anzeigen"), selection: $tab) {
                Text(L("Subtitles", "Untertitel")).tag(PanelTab.subtitles)
                Text(L("Transcript", "Transkript")).tag(PanelTab.transcript)
                Text(L("Tidy up", "Aufräumen")).tag(PanelTab.tidy)
            }.pickerStyle(.segmented).labelsHidden()
            switch tab {
            case .subtitles: subtitles
            case .transcript: SpeechTranscript(p: p)
            case .tidy: SpeechTidy(p: p)
            }
        }
        .padding(10)
        .onReceive(SubtitleJump.shared.$wish) { if $0?.project == ObjectIdentifier(p) { tab = .subtitles } }
        .task { languages = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) } + [language]).sorted() }
    }

    private var subtitles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("Language", "Sprache"), selection: $language) {
                ForEach(languages, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) }
            }
            if let f = job.progress {
                HStack {
                    ProgressView(value: f).accessibilityLabel(L("Listening", "Hört zu"))
                    Button(L("Cancel", "Abbrechen")) { job.cancel() }
                }
            } else {
                Button(p.subtitleLines.isEmpty ? L("Make subtitles", "Untertitel erstellen") : L("Make subtitles again", "Untertitel neu erstellen")) { job.start(p, language: language) }
                    .disabled(!p.ready || p.cuts.isEmpty)
                Button {
                    p.player.pause()
                    guard let row = p.addSubtitle(at: p.clock.now) else { return }
                    fresh = row
                    SubtitleJump.shared.wish = .init(project: ObjectIdentifier(p), row: row)
                } label: { Label(L("Line at the playhead", "Zeile am Abspielkopf"), systemImage: "plus") }
                    .disabled(p.cuts.isEmpty)
            }
            if !p.subtitleLines.isEmpty {
                SubtitleList(p: p, fresh: $fresh)
            } else {
                Spacer()
            }
        }
    }
}

/// The subtitles to read and change: text, start and end on the timeline, and how they look.
private struct SubtitleList: View {
    @ObservedObject var p: VideoProject
    @Binding var fresh: String?

    var body: some View {
        Picker(L("Style", "Stil"), selection: p.subtitleChoices.look) {
            Text(L("Outlined", "Umrandet")).tag(SubtitleLook.plain)
            Text(L("On a box", "Im Kasten")).tag(SubtitleLook.box)
            Text(L("Word by word", "Wort für Wort")).tag(SubtitleLook.word)
        }
        Picker(L("Position", "Position"), selection: p.subtitleChoices.place) {
            Text(L("Bottom", "Unten")).tag(SubtitlePlace.bottom)
            Text(L("Above the app overlays", "Über den App-Einblendungen")).tag(SubtitlePlace.safe)
            Text(L("Middle", "Mitte")).tag(SubtitlePlace.middle)
        }
        Picker(L("Size", "Größe"), selection: p.subtitleChoices.size) {
            Text(L("Small", "Klein")).tag(SubtitleSize.small)
            Text(L("Normal", "Normal")).tag(SubtitleSize.normal)
            Text(L("Large", "Groß")).tag(SubtitleSize.large)
        }
        HStack {
            Toggle(L("Show in the video", "Im Video zeigen"), isOn: p.subtitleChoices.burn)
            Spacer()
            Button(L("Save .srt …", ".srt sichern …")) { p.saveSRT() }
        }
        ScrollViewReader { list in
            // Not a List: that one moves up a little with every change and hides the first line.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(p.shownSubtitles, id: \.key) { s in
                        SubtitleRow(p: p, s: s, fresh: $fresh).id(s.key)
                        Divider()
                    }
                }.padding(8)
            }
            .onReceive(SubtitleJump.shared.$wish) { w in
                guard let w, w.project == ObjectIdentifier(p) else { return }
                // After the list is there: the panel or its tab may only just be opening.
                DispatchQueue.main.async { list.scrollTo(w.row, anchor: .center); SubtitleJump.shared.wish = nil }
            }
        }
    }
}

private struct SubtitleRow: View {
    let p: VideoProject
    let s: ShownLine
    @State private var text: String
    @State private var start: Double
    @State private var end: Double
    /// What this row itself just handed over; any other new text comes from outside.
    @State private var sent: String?
    @State private var was: SpeechLine?
    @FocusState private var typing: Bool
    @Binding var fresh: String?

    init(p: VideoProject, s: ShownLine, fresh: Binding<String?>) {
        self.p = p; self.s = s; _fresh = fresh
        _text = State(initialValue: s.text); _start = State(initialValue: s.start); _end = State(initialValue: s.end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Button { p.player.pause(); p.clock.scrub(to: s.start) } label: { Image(systemName: "play.circle") }
                    .buttonStyle(.plain).accessibilityLabel(L("Go to this line", "Zu dieser Zeile"))
                time(L("Start in seconds", "Start in Sekunden"), $start)
                Text("–")
                time(L("End in seconds", "Ende in Sekunden"), $end)
                Spacer()
                Button { p.removeSubtitle(s) } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).accessibilityLabel(L("Delete this subtitle", "Diesen Untertitel löschen"))
            }
            TextField(L("Text", "Text"), text: $text, axis: .vertical).focused($typing)
                .onSubmit { keep() }
                .onChange(of: typing) { if typing { was = p.wholeLine(s) } else { keep() } }
                // A pause in the typing is enough: Save, Export and the picture have the text without Return.
                .task(id: text) {
                    guard typing, (try? await Task.sleep(for: .seconds(0.6))) != nil else { return }
                    keep()
                }
        }
        .task { if fresh == s.key { typing = true; fresh = nil } }
        // Undone, or moved on the timeline.
        .onChange(of: s.text) { if sent != s.text { text = s.text }; sent = nil }
        .onChange(of: [s.start, s.end]) { start = s.start; end = s.end }
    }

    private func keep() {
        guard text != s.text else { return }
        sent = text
        p.setSubtitleText(s, text, was: was)
    }

    private func time(_ label: String, _ value: Binding<Double>) -> some View {
        TextField(label, value: value, format: .number.precision(.fractionLength(0...2))).labelsHidden().frame(width: 58).multilineTextAlignment(.trailing)
            .onChange(of: value.wrappedValue) { p.setSubtitleTimes(s, start: start, end: end) }
    }
}

/// In the save panel of the export (VideoExport.swift).
struct SubtitleFileToggle: View {
    @AppStorage(VideoProject.srtKey) private var srt = false
    var body: some View { Toggle(L("Also write subtitles (.srt)", "Auch Untertitel schreiben (.srt)"), isOn: $srt) }
}
