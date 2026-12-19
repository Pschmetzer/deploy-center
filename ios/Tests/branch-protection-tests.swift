// Checks of ios/App/BranchProtection.swift against ios/Tests/fixtures/branch-protection/cases.json, the verdicts of
// `deploys branch-protection` (tests/x/branch-protection.sh checks the CLI against the same file). Called from
// main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runBranchProtectionTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("branch-protection/cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "branch protection: the fixture can be read"); return
    }
    func opt(_ v: Any?) -> Bool? { v is NSNull || v == nil ? nil : (v as? NSNumber)?.boolValue }
    for c in cases {
        let name = c["case"] as? String ?? "?"
        let w = c["want"] as? [String: Any] ?? [:]
        let v = BranchProtection.verdict(BranchProtection.facts(c["row"] as? [String: Any] ?? [:]))
        let same = v.state.rawValue == w["state"] as? String && v.protected == opt(w["protected"]) && v.pullRequest == opt(w["pullRequest"])
            && v.statusChecks == opt(w["statusChecks"]) && v.forcePushBlocked == opt(w["forcePushBlocked"])
            && v.deletionBlocked == opt(w["deletionBlocked"]) && v.notes.map(\.rawValue) == (w["notes"] as? [String] ?? [])
        check(same, "branch protection: \(name)\(same ? "" : " (have \(v))")")
    }
    check(BranchProtection.Note.allCases.allSatisfy { !$0.text.isEmpty }, "branch protection: every note has a text")
    let v = BranchProtection.verdict(.init(repo: "acme-web/shop", defaultBranch: "main", isPrivate: false, branchProtected: false,
                                           branchChecks: 0, rules: [], classic: nil))
    check(BranchProtection.summary(v, repo: "acme-web/shop", branch: "main").contains("acme-web/shop main"), "branch protection: a summary")
}
