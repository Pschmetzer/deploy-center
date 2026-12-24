// Deploy Center — a report a card could not read: the script's own reason, not only the command to type.

import SwiftUI

extension Tool {
    /// A command's output for a report, and why there may be none in it: what the run said when it failed (or its
    /// `{"error": …}`), else that the answer could not be read. `why` is for when the report does not parse.
    static func answer(_ args: [String], timeout: Double = 120) async -> (data: Data?, why: String) {
        do {
            let data = try await run(args, timeout: timeout)
            let said = (try? JSONDecoder().decode(ScriptFailure.self, from: data))?.error
            return (data, said.map { shorten($0) } ?? L("The answer could not be read.", "Die Antwort ließ sich nicht lesen."))
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// A toast or a result line with the reason under it (not in the demo: it may name a real repo or folder).
    static func failure(_ text: String, _ why: String) -> String {
        Demo.on ? text : text + "\n" + LogTools.maskSecrets(shorten(why, max: 160))
    }
}

/// The card's own sentence, the reason under it, and "Try again".
struct CardFailure: View {
    let text: String
    let why: String
    let retry: @MainActor () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).foregroundStyle(Color.warningText)
            // Not in the demo: the reason may name a real repo or folder.
            if !Demo.on { Text(LogTools.maskSecrets(why)).foregroundStyle(.secondary).textSelection(.enabled) }
            Button(L("Try again", "Nochmal versuchen")) { Task { await retry() } }.controlSize(.small)
        }
        .font(.caption).fixedSize(horizontal: false, vertical: true)
    }
}
