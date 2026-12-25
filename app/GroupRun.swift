// Deploy Center — a deploy group from the command palette ("Deploy group web …"). The app starts nothing
// itself: it opens Terminal with `deploys group run <name>`, which shows the order, asks y/N, waits for each
// project to be live and stops at the first failure (lib/groups.sh).

import AppKit

enum GroupRun {
    /// The names `deploys group add` takes; one starting with "-" would be read as an option.
    static func isName(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix("-") && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    /// The Terminal script; nil for a name the script would not take. Never with --yes: the question stays.
    static func script(deploys: String, searchPath: String, name: String) -> String? {
        guard isName(name) else { return nil }
        func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return "#!/bin/zsh\nrm -f -- \"$0\"\nclear\nexport PATH=\(quoted(searchPath))\n\(quoted(deploys)) group run \(name)\necho\necho 'Done. You can close this window.'\n"
    }

    @MainActor static func open(_ name: String) -> Bool {
        guard let script = script(deploys: Tool.path, searchPath: Tool.searchPath, name: name) else { return false }
        return TerminalRun.openScript(script)
    }
}
