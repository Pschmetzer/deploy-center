// Deploy Center — Branches to clean up (`deploys stale-branches`, lib/x-stale-branches.sh): merged or long untouched
// branches in the projects' repos. The palette copies the list as Markdown; nothing is deleted from here.

import Foundation

enum StaleBranches {
    struct Report: Decodable, Equatable {
        struct Repo: Decodable, Equatable { let repo: String; let merged: Int; let stale: Int }
        let days: Int
        let repos: [Repo]
        let merged: Int
        let stale: Int
    }

    /// What `deploys stale-branches --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> Report? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// The toast after copying. Pure.
    static func line(_ r: Report?) -> String {
        guard let r else { return L("Branches copied", "Branches kopiert") }
        if r.merged + r.stale == 0 {
            return L("No branch to clean up – copied", "Kein Branch zum Aufräumen – kopiert")
        }
        return L("\(r.merged) merged and \(r.stale) stale branches in \(r.repos.count) repos – copied",
                 "\(r.merged) gemergte und \(r.stale) liegengebliebene Branches in \(r.repos.count) Repos – kopiert")
    }

    /// Runs `deploys stale-branches --markdown` and `--json`, copies the Markdown, says the count.
    @MainActor static func copy(_ store: Store) async {
        let a = await Tool.answer(["stale-branches", "--markdown"], timeout: 240)
        guard let md = a.data, let text = String(data: md, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not read the branches. In the terminal: deploys stale-branches", "Die Branches ließen sich nicht lesen. Im Terminal: deploys stale-branches"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        // The second read uses the comparisons the first one kept.
        store.show(Store.Toast(text: line(parse(try? await Tool.run(["stale-branches", "--json"], timeout: 240))), ok: true))
    }
}
