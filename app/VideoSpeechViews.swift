// Deploy Center — the speech panel of the video editor: the button in its toolbar and what it opens beside the preview.

import SwiftUI
@preconcurrency import Speech

/// The running recognition, kept while the panel is closed.
@MainActor final class SpeechJob: ObservableObject {
    static let languageKey = "videoSpeechLanguage"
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
            .toolbar { Button(L("Speech", "Sprache")) { open.toggle() }.help(L("Subtitles from what is said in the cut", "Untertitel aus dem, was im Schnitt gesagt wird")) }
            .inspector(isPresented: $open) { SpeechPanelView(p: p, job: job).inspectorColumnWidth(min: 260, ideal: 320, max: 460) }
    }
}

private struct SpeechPanelView: View {
    @ObservedObject var p: VideoProject
    @ObservedObject var job: SpeechJob
    @AppStorage(SpeechJob.languageKey) private var language = isGerman ? "de-DE" : "en-US"
    @State private var languages: [String] = []

    var body: some View {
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
            }
            List(Array(p.shownSubtitles.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading) {
                    Text(TimelineMath.label(s.start, digits: 1) + " – " + TimelineMath.label(s.end, digits: 1)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Text(s.text)
                }
                .contentShape(Rectangle()).onTapGesture { p.player.pause(); p.clock.scrub(to: s.start) }
            }
        }
        .padding(10)
        .task { languages = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) } + [language]).sorted() }
    }
}
