// Deploy Center — the part of the video editor (VideoEditor.swift) under the list that has to do with Claude.

import SwiftUI

struct VideoClaudeBar: View {
    @ObservedObject var p: VideoProject
    @ObservedObject private var sessions = SessionControlStore.shared
    @State private var request = ""
    /// The file as it is on disk now, when that is another cut than the one on screen.
    @State private var incoming: Incoming?
    /// How many variants lie beside the cut.
    @State private var variants = 0
    @State private var comparing = false
    private struct Incoming: Equatable { let data: Data, changes: [CutChange] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if p.claudeIsWorking {
                Label(L("A Claude session is working on this file", "Eine Claude-Sitzung arbeitet an dieser Datei"), systemImage: "sparkles")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let incoming { changed(incoming) }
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
                if variants > 0 { Button(L("Variants (\(variants)) …", "Varianten (\(variants)) …")) { comparing = true } }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .sheet(isPresented: $comparing) { VideoVariants(p: p) }
        .task {
            // By content and not by a file handle: that survives a file that is replaced as a whole.
            while !Task.isCancelled {
                look()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func look() {
        let now = p.diskChange().map { Incoming(data: $0.data, changes: $0.changes) }
        if now != incoming { incoming = now }
        let n = p.variants().count
        if n != variants { variants = n }
    }

    private func changed(_ i: Incoming) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("\(p.url.lastPathComponent) changed on disk. From your cut to the file:", "\(p.url.lastPathComponent) wurde geändert. Von deinem Schnitt zur Datei:")).bold()
            CutChangeList(changes: i.changes)
            if p.dirty {
                Text(L("You have unsaved changes. Accept keeps them in a file beside the cut, and ⌘Z brings them back.",
                       "Du hast ungesicherte Änderungen. „Übernehmen“ bewahrt sie in einer Datei daneben auf, und ⌘Z holt sie zurück."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("Accept", "Übernehmen")) { p.acceptFromDisk(); look() }.buttonStyle(.borderedProminent)
                Button(L("Keep mine", "Meinen behalten")) {
                    p.diskSeen(i.data); incoming = nil
                    p.note = L("Kept yours. Save writes it over the changed file.", "Deiner bleibt. „Sichern“ schreibt ihn über die geänderte Datei.")
                }
            }
        }
        .padding(8)
        .background(Color.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }

    private var wish: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func ask() {
        let w = wish
        guard !w.isEmpty else { return }
        p.askClaude { ClaudePrompt.change($0, w) }
    }
}
