// Deploy Center — Repo checks (`deploys repo-check`, lib/x-repo-check.sh): the seven checks of the projects' GitHub
// repos (security alerts, secret and code scanning, branch protection, Actions, runtimes, hygiene, bot pull requests)
// in one run, copied as Markdown from the command palette. Reads only.

import Foundation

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

    @MainActor static func copy(_ store: Store) async {
        // --exit-zero: a problem is an answer here, not a failure.
        let a = await Tool.answer(["repo-check", "--markdown", "--exit-zero"], timeout: 300)
        guard let md = a.data, let text = String(data: md, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not check the repos. In the terminal: deploys repo-check", "Die Repos ließen sich nicht prüfen. Im Terminal: deploys repo-check"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        store.show(Store.Toast(text: toast(text), ok: (problems(text) ?? 0) == 0))
    }
}
