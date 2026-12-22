// Deploy Center — the "Claude" menu of the video editor (VideoEditor.swift); the words are in VideoClaude.swift.

import SwiftUI

extension VideoProject {
    /// Opens Claude with a prompt about this cut. Changes are saved first, so Claude reads what is on screen.
    func askClaude(_ prompt: (String) -> String) {
        guard readable else { return }
        if dirty { save() }
        guard !dirty else { return }   // not saved after all: cancelled or failed
        ClaudeOpen.open(prompt: prompt(url.path))
    }

    /// Asks for the folder with the raw material. The new cut goes into a file beside this one, which stays as it is.
    func firstCutWithClaude() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = L("Choose the folder with the raw material", "Den Ordner mit dem Rohmaterial wählen")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let beside = url.deletingLastPathComponent()
        let name = CutFiles.free(url.lastPathComponent, "first", taken: (try? FileManager.default.contentsOfDirectory(atPath: beside.path)) ?? [])
        ClaudeOpen.open(prompt: ClaudePrompt.firstCut(folder: folder.path, into: beside.appendingPathComponent(name).path))
    }
}

struct VideoClaudeMenu: View {
    @ObservedObject var p: VideoProject

    var body: some View {
        Menu(L("Claude", "Claude")) {
            Button(L("Render with OpenMontage", "Mit OpenMontage rendern")) { p.askClaude(ClaudePrompt.render) }
            Divider()
            Button(L("Three variants of the opening", "Drei Varianten für den Anfang")) { p.askClaude(ClaudePrompt.openings) }
            Button(L("Find weak spots, as markers", "Schwache Stellen finden, als Marker")) { p.askClaude(ClaudePrompt.weakSpots) }
            Button(L("Title, description and hashtags", "Titel, Beschreibung und Hashtags")) { p.askClaude(ClaudePrompt.title) }
            Button(L("Translate the subtitles", "Untertitel übersetzen")) { p.askClaude(ClaudePrompt.translate) }
            Divider()
            Button(L("First cut from a folder of raw material …", "Erster Schnitt aus einem Ordner Rohmaterial …")) { p.firstCutWithClaude() }
        }
        .disabled(!p.readable)
        .help(L("Opens Claude with a prompt about this cut; you send it there. Changes are saved first.",
                "Öffnet Claude mit einem Prompt zu diesem Schnitt; abgeschickt wird er dort. Änderungen werden vorher gesichert."))
    }
}
