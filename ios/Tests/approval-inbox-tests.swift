// Checks of ios/App/ApprovalInbox.swift: GitHub's answers, the change class from a pull request's files (the rules of
// lib/risk.sh) and the filter "only my clients and teams". All names are made up.

import Foundation

func runApprovalInboxTests(fixtures: String) {
    typealias F = ApprovalInbox.File
    let asked: [String: Any] = ["number": 7, "title": "Checkout", "user": ["login": "dev-two"], "requested_reviewers": [["login": "dev-one"]],
                                "requested_teams": [["slug": "web"]], "created_at": "2026-12-20T10:00:00Z", "html_url": "https://github.com/acme/shop/pull/7"]
    let elsewhere: [String: Any] = ["number": 8, "html_url": "https://elsewhere.example.com/8"]
    let noNumber: [String: Any] = ["title": "no number"]
    let list: [Any] = [asked, elsewhere, noNumber]
    let prs = ApprovalInbox.pulls(list, repo: "acme/shop") ?? []
    check(prs.count == 2 && prs[0].reviewers == ["dev-one"] && prs[0].teams == ["web"] && prs[0].author == "dev-two", "inbox: a pull request is read")
    check(prs.count == 2 && prs[0].url != nil && prs[1].url == nil, "inbox: only github.com is linked")
    check(ApprovalInbox.pulls(["message": "Not Found"], repo: "acme/shop") == nil, "inbox: an object is not an empty list")
    let team: [String: Any] = ["slug": "web", "organization": ["login": "acme"]]
    let noOrg: [String: Any] = ["slug": "x"]
    check(ApprovalInbox.teams([team, noOrg] as [Any]) == ["acme/web"], "inbox: teams as org/slug")

    func cls(_ names: [String], title: String = "Change") -> ChangeClass { ApprovalInbox.changeClass(title: title, files: names.map { F(name: $0) }) }
    check(cls(["README.md"]) == .standard, "inbox class: a small change is standard")
    check(cls(["package.json", "package-lock.json"]) == .standard, "inbox class: dependencies with their manifest are standard")
    check(cls(["yarn.lock"]) == .normal, "inbox class: a lockfile without its manifest is normal")
    check(cls(["db/migrations/1_add.sql"]) == .normal && cls([".env.production"]) == .normal && cls(["vercel.json"]) == .normal,
          "inbox class: migrations, env and config are normal")
    check(cls([".env.example"]) == .standard, "inbox class: an example env file is not an env file")
    check(cls(["a.txt"], title: "Hotfix: checkout") == .emergency, "inbox class: a hotfix is an emergency")
    check(ApprovalInbox.changeClass(title: "Change", files: nil) == .normal, "inbox class: files not read is never standard")
    check(ApprovalInbox.changeClass(title: "Change", files: [F(name: "a.swift", lines: 900)]) == .normal, "inbox class: a large diff is normal")

    // The rules are lib/risk.sh's, word for word.
    let root = URL(fileURLWithPath: fixtures).appendingPathComponent("../../..").standardized
    let sh = (try? String(contentsOf: root.appendingPathComponent("lib/risk.sh"), encoding: .utf8)) ?? ""
    for (name, pattern) in [("re_mig", ApprovalInbox.migration), ("re_lock", ApprovalInbox.dependency), ("re_runtime", ApprovalInbox.runtime),
                            ("re_gen", ApprovalInbox.generated), ("re_env", ApprovalInbox.environment), ("re_cfg", ApprovalInbox.config)] {
        check(sh.contains("def \(name): \"" + pattern.replacingOccurrences(of: "\\", with: "\\\\") + "\";"), "inbox class: \(name) is lib/risk.sh's")
    }

    func entry(_ n: Int, _ why: Approvals.Why, clients: [String]) -> ApprovalInbox.Entry {
        .init(waiting: .init(pull: .init(repo: "acme/shop", number: n, author: "dev-two"), why: why), changeClass: .standard, clients: clients)
    }
    let all = [entry(1, .named, clients: ["North"]), entry(2, .named, clients: ["South"]), entry(3, .team("acme/web"), clients: []), entry(4, .named, clients: [])]
    check(ApprovalInbox.filtered(all, onlyMine: false, clients: []).count == 4, "inbox filter: off shows all")
    check(ApprovalInbox.filtered(all, onlyMine: true, clients: ["north"]).map(\.waiting.pull.number) == [1, 3], "inbox filter: my clients and my teams")
    check(ApprovalInbox.filtered(all, onlyMine: true, clients: []).map(\.waiting.pull.number) == [3], "inbox filter: no client picked leaves the team requests")

    // Age times risk: 10 h standard (10) < 4 h emergency (12) < 20 h standard (20); no time comes last.
    func aged(_ n: Int, hours: Double?, _ cls: ChangeClass) -> ApprovalInbox.Entry {
        var p = Approvals.PullRequest(repo: "acme/shop", number: n, author: "dev-two")
        p.createdAt = hours.map { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_800_000_000 - $0 * 3600)) }
        return .init(waiting: .init(pull: p, why: .named), changeClass: cls)
    }
    let waiting = [aged(1, hours: nil, .emergency), aged(2, hours: 10, .standard), aged(3, hours: 4, .emergency), aged(4, hours: 20, .standard)]
    check(ApprovalInbox.sorted(waiting, now: Date(timeIntervalSince1970: 1_800_000_000)).map(\.waiting.pull.number) == [4, 3, 2, 1], "inbox order: age times risk, no time last")

    let hidden = ApprovalInbox.text(all, hideNames: true, partial: false)
    check(hidden.contains("4") && !hidden.contains("acme"), "inbox text: hidden names leave only the number")
    check(ApprovalInbox.text(all, hideNames: false, partial: false).components(separatedBy: "\n").count == 5, "inbox text: a line each")

    let url = FileManager.default.temporaryDirectory.appendingPathComponent("approvals-\(UUID().uuidString).json")
    let value = ApprovalCount(count: 2, at: Date(timeIntervalSince1970: 1_800_000_000))
    ApprovalCount.write(value, to: url)
    check(ApprovalCount.read(url) == value, "approval count: written and read")
    check(!value.isStale(at: value.at.addingTimeInterval(3600)) && value.isStale(at: value.at.addingTimeInterval(7 * 3600)), "approval count: old after six hours")
    ApprovalCount.write(nil, to: url)
    check(ApprovalCount.read(url) == nil, "approval count: removed")
    check(AppLink.parse(URL(string: "deploycenter://approvals")!) == .approvals, "inbox: the widget's link")
    check(ChangeClass.allCases.allSatisfy { !ApprovalInbox.reviewTexts(for: $0).isEmpty && Set(ApprovalInbox.reviewTexts(for: $0)).count == ApprovalInbox.reviewTexts(for: $0).count },
          "inbox: every change class has review texts, each once")
    check(ApprovalInbox.reviewTexts(for: .emergency).first != ApprovalInbox.reviewTexts(for: .normal).first, "inbox: a hotfix offers its own text first")
}
