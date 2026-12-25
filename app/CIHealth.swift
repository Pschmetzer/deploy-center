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
        var markdown: String? = nil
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

    /// The table of `--json` (its `markdown` key); nil when the answer has none. Pure.
    static func markdown(_ data: Data?) -> String? {
        struct Answer: Decodable { let markdown: String }
        guard let data, let a = try? JSONDecoder().decode(Answer.self, from: data), !a.markdown.isEmpty else { return nil }
        return a.markdown
    }

    /// True while a read runs: it takes minutes, a second one would ask GitHub everything again.
    @MainActor private static var reading = false

    /// Runs `deploys ci-health --json` once, copies its Markdown, says what is red.
    @MainActor static func copy(_ store: Store) async {
        store.show(Store.Toast(text: L("Reading the CI runs …", "CI-Läufe werden gelesen …"), ok: true))
        guard !reading else { return }
        reading = true
        defer { reading = false }
        // --exit-zero: a red workflow is an answer here, not a failure.
        let a = await Tool.answer(["ci-health", "--json", "--exit-zero"], timeout: 240)
        guard let text = markdown(a.data) else {
            store.show(Store.Toast(text: Tool.failure(L("Could not read the CI runs. In the terminal: deploys ci-health", "Die CI-Läufe ließen sich nicht lesen. Im Terminal: deploys ci-health"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        let r = parse(a.data)
        store.show(Store.Toast(text: line(r), ok: (r?.red ?? 0) == 0))
    }
}
