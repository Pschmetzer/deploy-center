// Deploy Center — opening a folder in Terminal and a new Claude session with a prepared prompt.
// Nothing is sent by itself: Claude shows the prompt and the person sends it.

import AppKit

enum ClaudeLink {
    static func url(prompt: String) -> URL? {
        guard !prompt.isEmpty,
              let q = prompt.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?")))
        else { return nil }
        return URL(string: "claude://code/new?q=" + q)
    }

    static func open(prompt: String) {
        if let u = url(prompt: prompt) { NSWorkspace.shared.open(u) }
    }

    static func openInTerminal(_ path: String) {
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([URL(fileURLWithPath: path, isDirectory: true)], withApplicationAt: terminal,
                                configuration: NSWorkspace.OpenConfiguration())
    }

    static func showInFinder(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }

    /// The words for "continue the work in this folder".
    static func continuePrompt(path: String) -> String {
        L("Work in the folder \(path): look at git status and the last commits, and tell me where it stands.",
          "Arbeite im Ordner \(path): sieh dir git status und die letzten Commits an und sag mir, wie der Stand ist.")
    }

    /// The words for finishing work left behind in a checkout or worktree.
    static func finishPrompt(_ i: StrandedReport.Item) -> String {
        let branch = i.branch.isEmpty ? L("(no branch)", "(kein Branch)") : i.branch
        return L("""
        Finish the work left behind in the folder \(i.path) (branch \(branch)): \(i.changed) uncommitted files, \(i.unpushed) commits on no remote.
        First look at git status, git diff --stat and git log. Then finish it, test it, commit it, push a branch and open a pull request. Delete nothing.
        """, """
        Stelle die liegengebliebene Arbeit im Ordner \(i.path) fertig (Branch \(branch)): \(i.changed) nicht committete Dateien, \(i.unpushed) Commits auf keinem Remote.
        Sieh zuerst git status, git diff --stat und git log an. Dann stelle sie fertig, teste, committe, pushe einen Branch und öffne eine PR. Lösche nichts.
        """)
    }
}
