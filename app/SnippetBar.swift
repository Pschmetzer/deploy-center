// Deploy Center — your own short replies under the reply field of a session: one click sends one, the current text can be
// kept as a new one. The list is `deploys snippets`, so the terminal and the iPhone see the same one.

import SwiftUI

struct SnippetBar: View {
    /// What stands in the reply field right now.
    let text: String
    let send: (String) -> Void
    @State private var all: [String] = []
    @State private var problem: String?

    var body: some View {
        let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 4) {
            if !all.isEmpty || !draft.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(all.enumerated()), id: \.offset) { i, s in
                            Button(Demo.mask(s)) { send(s) }
                                .help(L("Sends this reply now", "Sendet diese Antwort sofort"))
                                .contextMenu { Button(L("Remove", "Entfernen"), role: .destructive) { change(["remove", "\(i + 1)"]) } }
                        }
                        if !draft.isEmpty, !all.contains(draft), !draft.contains(where: \.isNewline), draft.count <= 200, all.count < 10 {
                            Button(L("+ Keep as snippet", "+ Als Baustein merken")) { change(["add", "--stdin"], stdin: draft) }
                        }
                    }
                    .controlSize(.small)
                }
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
        .task { await load() }
    }

    private func load() async {
        all = ReplySnippets.parse(try? await Tool.run(["snippets", "list", "--json"], timeout: 30))
    }

    private func change(_ args: [String], stdin: String? = nil) {
        Task {
            problem = nil
            do { _ = try await Tool.run(["snippets"] + args, stdin: stdin, timeout: 30) } catch { problem = error.localizedDescription }
            await load()
        }
    }
}
