// Deploy Center — whether a Claude Code session works on the cut open in the video editor (VideoEditor.swift), as far
// as the sessions the app reads anyway (SessionControl.swift) tell: one whose running command names the file.

import AppKit

enum ClaudeWorking {
    /// Whether one of a session's `commands` names the file: by its path, or by its name from the cut's own folder.
    static func names(_ path: String, cwd: String, commands: [String]) -> Bool {
        let url = URL(fileURLWithPath: path), here = cwd == url.deletingLastPathComponent().path
        // Both must end there, and the name stand alone: "a.json" is not in "data.json" or "a.json.bak".
        let end = "($|[\\s\"';|&>)])"
        let full = NSRegularExpression.escapedPattern(for: path) + end
        let alone = "(^|[\\s\"'=/])" + NSRegularExpression.escapedPattern(for: url.lastPathComponent) + end
        return commands.contains { $0.range(of: full, options: .regularExpression) != nil || here && $0.range(of: alone, options: .regularExpression) != nil }
    }
}

extension VideoProject {
    /// A session whose turn has not ended and that has this file in a command right now.
    var claudeIsWorking: Bool {
        SessionControlStore.shared.live.contains { s in
            s.state != "waiting" && ClaudeWorking.names(url.path, cwd: s.cwd, commands: s.calls.map(\.command) + [s.bash?.command].compactMap { $0 })
        }
    }

    /// Before Save writes over a file Claude is working on; true when it may.
    func confirmClaudeWorking() -> Bool {
        guard claudeIsWorking else { return true }
        let a = NSAlert()
        a.messageText = L("Claude is working on \(url.lastPathComponent)", "Claude arbeitet gerade an \(url.lastPathComponent)")
        a.informativeText = L("Saving now can get in its way: it may write over your cut, or you over its changes.",
                              "Jetzt zu sichern kann sich damit kreuzen: Claude kann deinen Schnitt überschreiben oder du seine Änderungen.")
        a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Save anyway", "Trotzdem sichern"))
        return a.runModal() == .alertSecondButtonReturn
    }
}
