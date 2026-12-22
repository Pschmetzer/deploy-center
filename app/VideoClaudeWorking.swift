// Deploy Center — is a Claude session working on the cut that is open in the video editor (VideoEditor.swift)? Asked
// of the sessions the app already knows (SessionControl.swift, LocalSessions.swift): a working one whose command or
// transcript on this Mac names the file. Reads only.

import AppKit

enum ClaudeOnCut {
    /// A session that works right now.
    struct Session: Sendable {
        let id: String, name: String, cwd: String
        var commands: [String] = []
        var transcript: String?
    }

    /// The full path, or the file's name in a session that runs in the file's own folder.
    static func names(_ text: String, path: String, cwd: String) -> Bool {
        if text.contains(path) { return true }
        let file = path as NSString
        return cwd == file.deletingLastPathComponent && text.contains(file.lastPathComponent)
    }

    /// The name of the first of them that names the file. Reads the end of transcripts: not for the main thread.
    static func who(_ path: String, _ sessions: [Session]) -> String? {
        sessions.first { s in
            if s.commands.contains(where: { names($0, path: path, cwd: s.cwd) }) { return true }
            guard let f = s.transcript.map({ URL(fileURLWithPath: $0) }) ?? Transcript.file(session: s.id, cwd: s.cwd) else { return false }
            return names(end(of: f), path: path, cwd: s.cwd)
        }?.name
    }

    private static func end(of url: URL, bytes: UInt64 = 1_000_000) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// The sessions at work, from both lists; one that is in both counts once for each, which does no harm.
    @MainActor static func working() -> [Session] {
        let control = SessionControlStore.shared.live.filter { $0.state == "working" }.map { s in
            Session(id: s.session, name: Demo.mask(s.folder), cwd: s.cwd,
                    commands: s.calls.map(\.command) + (s.bash.map { [$0.command] } ?? []), transcript: s.transcript)
        }
        let local = (LocalSessionsMonitor.shared.snapshot?.sessions ?? []).filter { $0.state == "busy" || LocalSessionsText.isWorking($0) }.map { s in
            Session(id: s.sessionId, name: LocalSessionsText.name(s), cwd: s.cwd)
        }
        return control + local
    }
}

/// What the editor's windows last saw, for the question before Save.
@MainActor enum VideoClaudeWork {
    /// The session working on a cut, by the cut's path.
    static var on: [String: String] = [:]
}

extension VideoProject {
    /// Save asks first while a session works on this file: it would write over what that one is changing.
    func claudeAllowsSave() -> Bool {
        guard let who = VideoClaudeWork.on[url.path] else { return true }
        let a = NSAlert()
        a.messageText = L("Claude is working on this cut", "Claude arbeitet gerade an diesem Schnitt")
        a.informativeText = L("The session \(who) names \(url.lastPathComponent). Saving now writes over what it may be changing.",
                              "Die Sitzung \(who) nennt \(url.lastPathComponent). Jetzt zu sichern überschreibt, was sie vielleicht gerade ändert.")
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Save anyway", "Trotzdem sichern"))
        return a.runModal() == .alertSecondButtonReturn
    }
}
