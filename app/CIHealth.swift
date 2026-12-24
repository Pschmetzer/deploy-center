// Deploy Center — CI health (`deploys ci-health`, lib/x-ci-health.sh): the GitHub Actions workflows on each repo's
// default branch, red now first, with pass rate and flaky re-runs. The palette copies it as Markdown.

import Foundation

enum CIHealth {
    struct Report: Decodable, Equatable {
        struct Workflow: Decodable, Equatable { let name: String; let state: String; let passRate: Double; let flaky: Int }
        struct Repo: Decodable, Equatable { let repo: String; let red: Int; let workflows: [Workflow] }
        let days: Int
        let repos: [Repo]
        let red: Int
        let flaky: Int
    }

    /// What `deploys ci-health --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> Report? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// The first red workflow: "acme/shop: CI". Pure.
    static func firstRed(_ r: Report) -> String? {
        for repo in r.repos { if let w = repo.workflows.first(where: { $0.state == "red" }) { return "\(repo.repo): \(w.name)" } }
        return nil
    }

    /// The toast after copying. Pure.
    static func line(_ r: Report?) -> String {
        guard let r else { return L("CI health copied", "CI-Zustand kopiert") }
        if r.repos.isEmpty { return L("No workflow runs on the default branches – copied", "Keine Workflow-Läufe auf den Standard-Branches – kopiert") }
        if r.red == 0 { return L("CI is green everywhere – copied", "CI ist überall grün – kopiert") }
        let first = firstRed(r).map { Demo.mask($0) } ?? ""
        return L("\(r.red) red now (\(first)) – copied", "\(r.red) gerade rot (\(first)) – kopiert")
    }

    /// Runs `deploys ci-health --markdown` and `--json --exit-zero`, copies the Markdown, says what is red.
    @MainActor static func copy(_ store: Store) async {
        // --exit-zero: a red workflow is an answer here, not a failure.
        let a = await Tool.answer(["ci-health", "--markdown", "--exit-zero"], timeout: 240)
        guard let md = a.data, let text = String(data: md, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not read the CI runs. In the terminal: deploys ci-health", "Die CI-Läufe ließen sich nicht lesen. Im Terminal: deploys ci-health"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        let r = parse(try? await Tool.run(["ci-health", "--json", "--exit-zero"], timeout: 240))
        store.show(Store.Toast(text: line(r), ok: (r?.red ?? 0) == 0))
    }
}
