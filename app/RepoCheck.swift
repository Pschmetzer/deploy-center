// Deploy Center — Repo checks (`deploys repo-check`, lib/x-repo-check.sh): the seven checks of the projects' GitHub
// repos (security alerts, secret and code scanning, branch protection, Actions, runtimes, hygiene, bot pull requests)
// in one run, copied as Markdown from the command palette. Reads only.

import AppKit

enum RepoCheck {
    /// The number of problems in the Markdown's heading ("## Repo checks: 4 problems"); nil when there is none. Pure.
    static func problems(_ markdown: String) -> Int? {
        guard let r = markdown.range(of: #"^## Repo checks: ([0-9]+) problems?"#, options: .regularExpression) else { return nil }
        return Int(markdown[r].split(separator: " ")[3])
    }

    /// The toast after copying. Pure.
    static func toast(_ markdown: String) -> String {
        switch problems(markdown) {
        case .some(0): return L("Repo checks: nothing to fix – copied", "Repo-Checks: nichts zu beheben – kopiert")
        case .some(1): return L("Repo checks: 1 problem – copied", "Repo-Checks: 1 Problem – kopiert")
        case .some(let n): return L("Repo checks: \(n) problems – copied", "Repo-Checks: \(n) Probleme – kopiert")
        case .none: return L("Repo checks – copied", "Repo-Checks – kopiert")
        }
    }

    /// The toast when the clipboard changed while the checks ran: the report waits behind a button. Pure.
    static func changedToast(_ markdown: String) -> String {
        L("Repo checks done – the clipboard changed meanwhile", "Repo-Checks fertig – die Zwischenablage hat sich inzwischen geändert")
    }

    @MainActor static func copy(_ store: Store) async {
        // Says at once that it is checking (up to five minutes); a failure is a failure, not an empty answer.
        store.show(Store.Toast(text: L("Checking the repos …", "Prüfe die Repos …"), ok: true, urgent: true))
        let before = NSPasteboard.general.changeCount
        let data: Data
        // --exit-zero: a problem is an answer here, not a failure.
        do { data = try await Tool.run(["repo-check", "--markdown", "--exit-zero"], timeout: 300) } catch {
            let reason = (error as? ToolError)?.message ?? error.localizedDescription
            store.show(Store.Toast(text: L("Could not check the repos: \(reason)", "Die Repos ließen sich nicht prüfen: \(reason)"), ok: false))
            return
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: L("The repo check returned nothing. In the terminal: deploys repo-check", "Die Repo-Prüfung lieferte nichts. Im Terminal: deploys repo-check"), ok: false))
            return
        }
        if NSPasteboard.general.changeCount != before {
            store.show(Store.Toast(text: changedToast(text), ok: (problems(text) ?? 0) == 0, undoLabel: L("Copy", "Kopieren"), undo: { Pasteboard.copy(text) }))
            return
        }
        Pasteboard.copy(text)
        store.show(Store.Toast(text: toast(text), ok: (problems(text) ?? 0) == 0))
    }
}
