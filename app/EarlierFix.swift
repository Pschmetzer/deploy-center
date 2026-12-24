// Deploy Center — "this error came before": what helped the last time, under the build log of a failed deploy
// (`deploys recurring`, lib/x-recurring.sh: project memory, autofix and the history). Read only, no GitHub call.

import SwiftUI

struct RecurringReport: Decodable {
    struct Fix: Decodable, Equatable { let when: String?; let fix: String? }
    let known: [Fix]

    /// The closest earlier fix as a sentence; nil when none says what helped.
    var sentence: String? {
        guard let f = known.first(where: { !($0.fix ?? "").isEmpty }), var fix = f.fix else { return nil }
        if fix.hasPrefix("→") { fix = String(fix.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard let day = f.when else { return L("This error came before. It helped: \(fix)", "Diesen Fehler gab es schon. Geholfen hat: \(fix)") }
        return L("This error came on \(day). It helped: \(fix)", "Dieser Fehler kam am \(day). Geholfen hat: \(fix)")
    }
}

struct EarlierFixLine: View {
    /// "platform/name", as the card gets it.
    let project: String
    let line: String
    @State private var sentence: String?

    var body: some View {
        Group {
            if let sentence {
                Text(sentence).font(.caption).textSelection(.enabled).padding(.horizontal, 12).padding(.top, 4)
            }
        }
        .alwaysThere()
        .task(id: project + "|" + line) {
            sentence = nil
            guard !line.isEmpty, project.contains("/"), !Demo.on else { return }
            let args = ["recurring", project.replacingOccurrences(of: "/", with: ":"), "--line", line, "--offline", "--json"]
            sentence = (try? await Tool.json(args, as: RecurringReport.self, timeout: 30))?.sentence
        }
    }
}
