// Deploy Center — the part of the video editor (VideoEditor.swift) under the list that has to do with Claude.

import SwiftUI

struct VideoClaudeBar: View {
    @ObservedObject var p: VideoProject
    @State private var request = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(L("Tell Claude what to change", "Sag Claude, was sich ändern soll"), text: $request)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(ask)
                Menu(L("Examples", "Beispiele")) {
                    ForEach(ClaudePrompt.examples, id: \.self) { e in Button(e) { request = e } }
                }
                .fixedSize()
                Button(L("Ask Claude", "Claude fragen"), action: ask)
                    .disabled(wish.isEmpty || !p.readable)
                    .help(L("Opens Claude with your wish and the name of this file; you send it there.",
                            "Öffnet Claude mit deinem Wunsch und dem Namen dieser Datei; abgeschickt wird er dort."))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }

    private var wish: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func ask() {
        let w = wish
        guard !w.isEmpty else { return }
        p.askClaude { ClaudePrompt.change($0, w) }
    }
}
