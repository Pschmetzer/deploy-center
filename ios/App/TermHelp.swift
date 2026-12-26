// Deploy Center for iPhone — a "what does this word mean?" beside a word of the trade: one sentence (shared/Glossary.swift).

import SwiftUI

struct TermHelp: View {
    let term: GlossaryTerm
    @State private var shown = false
    private var german: Bool { L("en", "de") == "de" }

    private var word: String { term.title(german: german) }

    var body: some View {
        Button { shown = true } label: { Label(L("What does “\(word)” mean?", "Was heißt „\(word)“?"), systemImage: "questionmark.circle") }
            .buttonStyle(.borderless)
            .popover(isPresented: $shown) {
                Text(term.text(german: german))
                    .font(.callout).fixedSize(horizontal: false, vertical: true).padding().frame(idealWidth: 300).presentationCompactAdaptation(.popover)
            }
    }
}
