// Checks of ios/App/ChangeLog.swift (IDEEN-74 L 913, 931–936): events from the journal, production variables (names
// only), domains and auto-deploy, the merge, the monthly class counts and the deploys whose check is still open.
// Made-up projects only. Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runChangeLogTests() {
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }
    let utc = TimeZone(identifier: "UTC")!

    // From the journal (933, 935)
    let live = ChangeLog.fromJournal(["at": "2026-12-10T10:00:00Z", "name": "shop-web", "result": "live", "by": "dev-one", "changeClass": "normal"])
    check(live?.kind == .deploy && live?.failed == false && live?.changeClass == .normal && live?.by == "dev-one", "change log: a live deploy with its class")
    let failed = ChangeLog.fromJournal(["at": "2026-12-11T10:00:00.123Z", "name": "shop-web", "result": "failed", "detail": "Build failed", "changeClass": "emergency"])
    check(failed?.failed == true && failed?.title == "Deploy failed: Build failed", "change log: a failure, fractional seconds")
    check(ChangeLog.fromJournal(["at": "2026-12-11T10:00:00Z", "name": "shop-web", "result": "rollback"])?.kind == .rollback, "change log: a rollback")
    check(ChangeLog.fromJournal(["at": "2026-12-11T10:00:00Z", "name": "shop-web", "result": "forced", "detail": "hotfix"])?.title == "Rule overridden (--force): hotfix", "change log: --force")
    check(ChangeLog.fromJournal(["at": "2026-12-11T10:00:00Z", "name": "shop-web", "result": "preview"]) == nil, "change log: a preview is no change")
    check(ChangeLog.fromJournal(["at": "yesterday", "name": "shop-web", "result": "live"]) == nil && ChangeLog.fromJournal(["result": "live"]) == nil, "change log: unreadable lines")

    // Variables, domains, auto-deploy (933, 934)
    let env = ChangeLog.envChange(project: "shop-web", names: ["B_KEY", "A_URL", "B_KEY", ""], target: "production", at: at("2026-12-12T09:00:00Z"))
    check(env?.title == "Production variables changed: A_URL, B_KEY", "change log: variable names, sorted, once")
    check(ChangeLog.envChange(project: "shop-web", names: ["A"], target: "preview", at: Date()) == nil, "change log: preview variables are no change")
    check(ChangeLog.envChange(project: "shop-web", names: [], target: "production", at: Date()) == nil, "change log: no names, no event")
    let many = ChangeLog.envChange(project: "shop-web", names: (1...12).map { "K\($0)" }, target: "Production", at: Date())
    let t = many?.title ?? ""
    check(t.hasSuffix(" …") && t.contains("K7") && !t.contains("K9"), "change log: at most ten names")
    let dom = ChangeLog.domainChange(project: "shop-web", domain: "shop.example.com", added: true, at: at("2026-12-13T09:00:00Z"))
    check(dom.title == "Domain added: shop.example.com" && dom.kind == .domain, "change log: a domain")
    let auto = ChangeLog.autoDeployChange(project: "shop-api", on: false, at: at("2026-12-14T09:00:00Z"))
    check(auto.title == "Auto-deploy turned off" && auto.kind.rawValue == "auto-deploy", "change log: auto-deploy")

    // Merge (936)
    let all = ChangeLog.merged([[live!, failed!], [env!, dom, live!], [auto]])
    check(all.map(\.kind) == [.autoDeploy, .domain, .env, .deploy, .deploy], "change log: newest first, the same event once")
    check(ChangeLog.merged([[live!, failed!, auto]], project: "shop-api") == [auto], "change log: one project")
    check(ChangeLog.merged([[live!, failed!, auto]], limit: 2).count == 2, "change log: the limit")
    check(ChangeLog.line(auto) == "2026-12-14T09:00:00Z  shop-api  Auto-deploy turned off", "change log: a line")

    // Months (931, 932)
    var evs: [ChangeLog.Event] = []
    for i in 0..<9 { evs.append(.init(at: at("2026-12-0\(i + 1)T12:00:00Z"), kind: .deploy, project: "p", title: "", failed: i < 3, changeClass: .normal)) }
    evs.append(.init(at: at("2026-12-20T12:00:00Z"), kind: .deploy, project: "p", title: "", failed: true, changeClass: .emergency))
    evs.append(.init(at: at("2026-11-30T23:30:00Z"), kind: .deploy, project: "p", title: "", changeClass: .standard))
    evs.append(.init(at: at("2026-12-20T13:00:00Z"), kind: .deploy, project: "p", title: ""))      // no class: not counted
    evs.append(.init(at: at("2026-12-20T13:00:00Z"), kind: .rollback, project: "p", title: ""))
    let ms = ChangeLog.months(evs, zone: utc)
    check(ms.map(\.month) == ["2026-11", "2026-12"] && ms[1].changes == 10, "change stats: months, classed deploys only")
    check(ChangeLog.months(evs, zone: TimeZone(identifier: "Europe/Berlin")!).map(\.month) == ["2026-12"], "change stats: the team's zone")
    check(ms[1].emergencyShare == 0.1 && ms[1].emergencyAboveTarget, "change stats: 10 % emergency is at the aim's edge")
    check(ms[1].failureRate(.normal).map { abs($0 - 1.0 / 3.0) < 0.001 } == true && ms[1].failureRate(.emergency) == 1 && ms[1].failureRate(.standard) == nil,
          "change stats: change failure rate per class")
    check(ChangeLog.says(ms[1]) == "2026-12: 10 changes, 10 % emergency (aim: under 10 %)", "change stats: said")
    check(ChangeLog.says(ms[0]) == "2026-11: 1 changes, 0 % emergency", "change stats: under the aim")
    check(ChangeLog.says(.init(month: "2026-10")) == "2026-10: no classed changes", "change stats: empty month")

    // Check after going live (913)
    let now = at("2026-12-18T12:00:00Z")
    let d1 = ChangeLog.Event(at: at("2026-12-18T11:00:00Z"), kind: .deploy, project: "shop-web", title: "")
    let d2 = ChangeLog.Event(at: at("2026-12-18T11:50:00Z"), kind: .deploy, project: "shop-api", title: "")
    let d3 = ChangeLog.Event(at: at("2026-12-16T11:00:00Z"), kind: .deploy, project: "old-one", title: "")
    let d4 = ChangeLog.Event(at: at("2026-12-18T10:00:00Z"), kind: .deploy, project: "help", title: "", failed: true)
    let open = ChangeLog.unverified([d1, d2, d3, d4], verified: [:], now: now)
    check(open == [.init(project: "shop-web", at: d1.at, minutes: 60)], "verify: only the live one past 30 min and within a day")
    check(ChangeLog.unverified([d1], verified: ["shop-web": at("2026-12-18T11:20:00Z")], now: now).isEmpty, "verify: confirmed after it went live")
    check(ChangeLog.unverified([d1], verified: ["shop-web": at("2026-12-18T10:20:00Z")], now: now).count == 1, "verify: an older confirmation does not count")
    let r = ChangeLog.reminder(open[0])
    check(r.title == "Check shop-web after its deploy" && r.body.hasPrefix("Live for 60 min"), "verify: the reminder")

    // The audit log keeps the class and the confirmation (906, 914)
    check(AuditLog.Event(rawValue: "deploy.verified") == .verified, "audit: deploy.verified")
}
