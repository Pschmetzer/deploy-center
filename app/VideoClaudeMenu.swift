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
}

struct VideoClaudeMenu: View {
    @ObservedObject var p: VideoProject

    var body: some View {
        Menu(L("Claude", "Claude")) {
            Button(L("Render with OpenMontage", "Mit OpenMontage rendern")) { p.askClaude(ClaudePrompt.render) }
        }
        .disabled(!p.readable)
        .help(L("Opens Claude with a prompt about this cut; you send it there. Changes are saved first.",
                "Öffnet Claude mit einem Prompt zu diesem Schnitt; abgeschickt wird er dort. Änderungen werden vorher gesichert."))
    }
}
