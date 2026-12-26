// Deploy Center — the "Claude" menu of the video editor (VideoEditor.swift); the words are in VideoClaude.swift.

import SwiftUI

extension VideoProject {
    /// Opens Claude with a prompt about this cut. Changes are saved first, so Claude reads what is on screen.
    func askClaude(_ prompt: (String) -> String) {
        guard readable, claudeCanName(url.path) else { return }
        if dirty { save() }
        guard !dirty else { return }   // not saved after all: cancelled or failed
        ClaudeOpen.open(prompt: prompt(url.path))
    }
}

extension VideoProject {
    /// A line break in a name would split the prompt: such a path is not handed over.
    func claudeCanName(_ path: String) -> Bool {
        guard path.rangeOfCharacter(from: .newlines) != nil else { return true }
        note = L("A name with a line break cannot be given to Claude.", "Ein Name mit Zeilenumbruch lässt sich nicht an Claude geben.")
        return false
    }
}

struct VideoClaudeMenu: View {
    @ObservedObject var p: VideoProject

    /// The place of a new file beside the cut, "<name of the cut>-<suffix>.json".
    private func beside(_ suffix: String) -> String {
        p.url.deletingLastPathComponent().appendingPathComponent(CutFiles.free(p.url.lastPathComponent, suffix, taken: p.claudeFolderNames())).path
    }

    private func firstCut() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = L("Choose the folder with the raw material", "Den Ordner mit dem Rohmaterial wählen")
        guard panel.runModal() == .OK, let folder = panel.url?.path, p.claudeCanName(folder) else { return }
        p.askClaude { ClaudePrompt.firstCut(folder, like: $0, into: beside("first-cut")) }
    }

    var body: some View {
        Menu(L("Claude", "Claude")) {
            Button(L("Render with OpenMontage", "Mit OpenMontage rendern")) { p.askClaude(ClaudePrompt.render) }
            Divider()
            Button(L("Three other openings", "Drei andere Anfänge")) {
                p.askClaude { path in ClaudePrompt.openings(path, (1...3).map { beside("opening-\($0)") }) }
            }
            Button(L("Five short vertical clips", "Fünf kurze Hochkant-Clips")) {
                p.askClaude { path in ClaudePrompt.shortClips(path, (1...5).map { beside("clip-\($0)") }) }
                p.note = L("Send the prompt in Claude. The clips then show under Variants; open the ones you want.",
                           "Schick den Prompt in Claude ab. Die Clips stehen danach unter Varianten; öffne die, die du willst.")
            }
            .disabled(p.subtitleLines.isEmpty)
            .help(L("From what is said: make subtitles first. Each suggestion is a cut of its own.",
                    "Nach dem Gesagten: erst Untertitel erstellen. Jeder Vorschlag ist ein eigener Schnitt."))
            Button(L("Find weak spots, as markers", "Schwache Stellen als Marker")) { p.askClaude(ClaudePrompt.weakSpots) }
            Button(L("Title, description, hashtags", "Titel, Beschreibung, Hashtags")) { p.askClaude(ClaudePrompt.title) }
            Menu(L("Translate subtitles", "Untertitel übersetzen")) {
                ForEach([("en", "English"), ("de", "Deutsch"), ("es", "Español"), ("fr", "Français"), ("it", "Italiano"), ("pt", "Português")], id: \.0) { code, name in
                    Button(name) { p.askClaude { ClaudePrompt.translate($0, to: name, into: beside("subtitles-" + code)) } }
                }
            }
            .disabled(p.subtitleLines.isEmpty)
            Button(L("First cut from raw material …", "Erster Schnitt aus Rohmaterial …"), action: firstCut)
        }
        .disabled(!p.readable)
        .help(L("Opens Claude with a prompt about this cut; you send it there. Changes are saved first.",
                "Öffnet Claude mit einem Prompt zu diesem Schnitt; abgeschickt wird er dort. Änderungen werden vorher gesichert."))
    }
}
