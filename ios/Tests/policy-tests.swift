// Checks of ios/App/Policy.swift: the decision table (tests/fixtures/shared/policy-table.json, which `deploys policy decide`
// answers too), fail closed, the codes, the version hash, the audit entry, exceptions, the policy parts of the team file,
// the shared text, the drift and the time one decision takes. Called from main.swift and ios/Tests/team-rules.sh.

import Foundation

func runPolicyTests(fixtures: String) {
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }

    // The decision table
    let table = fixtures + "/../../../tests/fixtures/shared/policy-table.json"
    let top = (try? JSONSerialization.jsonObject(with: FileManager.default.contents(atPath: table) ?? Data())) as? [String: Any]
    let cases = top?["cases"] as? [[String: Any]] ?? []
    check(cases.count >= 50, "policy table: at least 50 cases (\(cases.count))")
    var bad: [String] = []
    for c in cases {
        let name = c["case"] as? String ?? "?"
        guard let o = c["facts"] as? [String: Any], let f = Policy.facts(json: o) else { bad.append(name + " (facts unreadable)"); continue }
        let want = c["want"] as? [String] ?? ["?"]
        let got = Policy.combine(f).codes
        if got != want { bad.append("\(name): \(got) ≠ \(want)") }
        // The facts make the same JSON again (what deploys policy decide reads).
        if let back = Policy.facts(json: Policy.json(f)), back != f { bad.append(name + " (json round trip)") }
    }
    check(bad.isEmpty, "policy table: every case decides as written \(bad.prefix(5))")
    check(Policy.facts(json: ["kind": "deploy", "typo": true]) == nil && Policy.facts(json: ["kind": "launch"]) == nil, "policy table: unknown keys and kinds are refused")

    // Fail closed: a check that could not be made refuses every action, at every stage.
    var open = true
    for stage in Policy.order { for k in Policy.Kind.allCases {
        var f = Policy.Facts(); f.kind = k; f.failed = [stage]
        if Policy.combine(f).allowed { open = false }
    } }
    check(open, "policy: a failed check at any stage refuses every action")

    // The codes
    let names = Policy.codes.map(\.code)
    check(Set(names).count == names.count, "policy codes: unique")
    check(Policy.codes.allSatisfy { !$0.en.isEmpty && !$0.de.isEmpty && $0.en != $0.de && !$0.todoEn.isEmpty && $0.todoEn != $0.todoDe },
          "policy codes: each has a text and what to do, in English and German")
    check(Policy.codes.allSatisfy { $0.stage.isEmpty || Policy.order.contains($0.stage) }, "policy codes: each stage is in the order")
    for want in ["role.viewer", "freeze.active", "approval.missing", "mdm.deploy.off", "hours.outside", "ticket.missing", "device.passcode"] {
        check(names.contains(want), "policy codes: \(want) is there")
    }

    // Version
    var a = Policy.Facts(); a.freeze = true
    var b = a; b.need = 1
    check(Policy.version(a) == Policy.version(a) && Policy.version(a) != Policy.version(b) && Policy.version(a).count == 12, "policy version: stable, and changes with the inputs")

    // Audit entry
    let d = Policy.combine(a)
    let e = Policy.auditEntry(d, kind: .deploy, project: "shop-web", platform: "Vercel", at: at("2026-12-16T10:00:00Z"))
    check(e?.event == .refused && e?.detail.contains("freeze.active") == true && e?.detail.contains(d.version) == true, "policy audit: a refusal is logged with codes and version")
    check(Policy.auditEntry(Policy.combine(Policy.Facts()), kind: .deploy, project: "x", platform: "Vercel", at: Date()) == nil, "policy audit: nothing for an allowed action")
    if let e { check(AuditLog.line(e, prevLine: nil)?.contains("policy.refused") == true, "policy audit: the entry makes a log line") }
    check(Policy.explain(d).first?.contains("frozen") == true, "policy: the reason reads as text with what to do")

    // Extras of the team file
    let file = """
    {"previewPolicy": {"approvals": 1, "window": true}, "rollbackPolicy": {"allow": false}, "bulkPolicy": {"max": 3, "approvals": 2},
     "requireTicket": true,
     "projects": {"shop-docs": {"requireTicket": false, "rollbackPolicy": {"allow": true, "approvals": 1}}},
     "exceptions": [{"project": "shop-web", "rule": "window", "until": "2026-12-20", "reason": "Launch week"},
                    {"project": "shop-api", "rule": "window", "until": "2026-12-01", "reason": "Old"},
                    {"project": "shop-web", "rule": "ticket", "until": "2026-12-31", "reason": " "},
                    {"project": "shop-web", "rule": "freeze", "until": "2026-12-31", "reason": "No"}]}
    """
    let x = Policy.extras(Data(file.utf8))
    check(x.previewApprovals == 1 && x.previewWindow && !x.rollbackAllow && x.bulkMax == 3 && x.bulkApprovals == 2 && x.requireTicket, "policy extras: read")
    check(x.exceptions.count == 2 && x.problems.count == 2, "policy extras: an exception without a reason and one for a freeze do not count \(x.problems)")
    let docs = Policy.extras(Data(file.utf8), project: "shop-docs")
    check(!docs.requireTicket && docs.rollbackAllow && docs.rollbackApprovals == 1, "policy extras: a project's entry replaces the top one")
    check(Policy.extras(Data(#"{"bulkPolicy": {"max": true}}"#.utf8)).problems.count == 1, "policy extras: a Bool is no number")
    check(Policy.excepted(x.exceptions, project: "shop-web", now: at("2026-12-20T23:00:00Z")) == ["window"], "policy exceptions: counts until its day ends")
    check(Policy.excepted(x.exceptions, project: "shop-api", now: at("2026-12-16T10:00:00Z")).isEmpty, "policy exceptions: an ended exception does not count")
    check(Policy.excepted(x.exceptions, project: "shop-web", now: at("2026-12-21T00:00:01Z")).isEmpty, "policy exceptions: not the day after")
    check(Policy.expiring(x.exceptions, now: at("2026-12-16T10:00:00Z")).map(\.project) == ["shop-web"], "policy exceptions: ending within 7 days")
    check(Policy.expiring(x.exceptions, now: at("2026-11-20T10:00:00Z")).isEmpty, "policy exceptions: not 19 days ahead")
    check(Policy.reportLines(x.exceptions, now: at("2026-12-16T10:00:00Z")).contains { $0.contains("shop-api") && $0.contains("ended") }, "policy exceptions: the report marks ended ones")

    // Tickets
    check(Policy.hasTicket("Fix login (OPS-123)") && Policy.hasTicket("Fix login, closes #42") && !Policy.hasTicket("Fix login") && !Policy.hasTicket("UTF-8 issue") && !Policy.hasTicket("ISO-8601 dates"),
          "policy tickets: OPS-123 and #42, not UTF-8")
    // The pull request's own number is no ticket (the same cases as change_ticket_in, lib/x-change.sh).
    for (message, ticket) in [("Fix (#12)", nil), ("Merge pull request #42 from acme/fix", nil), ("Fix (#12)\r\n\r\nMore words", nil),
                              ("Fix (#12)\n\ncloses #7", "#7"), ("Fix (OPS-5) (#12)", "OPS-5"), ("Undo (#12) by hand", "#12")] as [(String, String?)] {
        check(Policy.hasTicket(message) == (ticket != nil) && Ticket.find(in: message) == ticket, "policy tickets: \(message.debugDescription)")
    }

    // From the real inputs
    let team = TeamRules.parse(Data(#"{"approvals": 1, "freeze": {"from": "2026-12-24", "to": "2026-12-26"}, "observers": ["watcher"]}"#.utf8))
    var ctx = Policy.Context()
    ctx.rules = TeamRules.rules(for: "shop-web", in: team); var clean = x; clean.problems = []
    ctx.extras = clean; ctx.login = "dev-one"
    ctx.approvals = .found([TeamRules.Approval(user: "dev-two", via: "review", url: nil, at: "2026-12-16T09:00:00Z")]); ctx.now = at("2026-12-16T10:00:00Z")
    ctx.ticketText = "Fix (OPS-7)"
    check(Policy.decide(.deploy, project: "shop-web", ctx).allowed, "policy decide: approved, no freeze, ticket named")
    ctx.now = at("2026-12-25T10:00:00Z")
    check(Policy.decide(.deploy, project: "shop-web", ctx).codes.first == "freeze.active", "policy decide: the freeze from the team file")
    check(Policy.decide(.cancel, project: "shop-web", ctx).allowed, "policy decide: cancel in a freeze")
    check(Policy.decide(.rollback, project: "shop-web", ctx).codes == ["rollback.off"], "policy decide: rollbackPolicy from the team file")
    ctx.now = at("2026-12-16T10:00:00Z"); ctx.ticketText = ""
    check(Policy.decide(.deploy, project: "shop-web", ctx).codes == ["ticket.missing"], "policy decide: requireTicket")
    ctx.login = "watcher"
    check(Policy.decide(.deploy, project: "shop-web", ctx).codes.first == "role.observer", "policy decide: an observer")
    ctx.login = nil
    check(Policy.decide(.deploy, project: "shop-web", ctx).codes.first == "login.unknown", "policy decide: no login with observers listed")
    ctx.login = "dev-one"; ctx.ticketText = "OPS-1"; ctx.teamAt = at("2026-12-16T08:30:00Z")
    check(Policy.decide(.deploy, project: "shop-web", ctx).codes == ["team.stale"], "policy decide: Mac team rules older than an hour are not used")
    ctx.teamAt = at("2026-12-16T09:30:00Z")
    check(Policy.decide(.deploy, project: "shop-web", ctx).allowed, "policy decide: Mac team rules within the hour count")
    ctx.approvals = nil
    check(Policy.decide(.deploy, project: "shop-web", ctx).codes == ["approval.unreadable"], "policy decide: approvals not checked")
    ctx.managed = ManagedConfig.read(["allowDeployFromPhone": false, "blockedProjects": ["shop-*"]])
    let codes = Policy.decide(.deploy, project: "shop-web", ctx).codes
    check(codes.prefix(2) == ["mdm.deploy.off", "mdm.project.blocked"] && codes.count == 3, "policy decide: MDM first, then the rest, all of them \(codes)")

    // Text and drift
    let text = Policy.describe(managed: ctx.managed, rules: ctx.rules, extras: x, project: "shop-web")
    check(text.contains("[MDM]") && text.contains("[team]") && text.contains("window") && text.contains("device → mdm"), "policy text: rules with their sources")
    check(!text.contains("dev-one") && !text.contains("watcher"), "policy text: no logins")
    let drift = Policy.drift(managed: ctx.managed, rules: ctx.rules, extras: x, project: "shop-web")
    check(drift.count == 2, "policy drift: deploys off and the block are set on the device only \(drift)")
    check(Policy.drift(managed: ManagedConfig(), rules: ctx.rules, extras: x, project: "shop-web").isEmpty, "policy drift: none without MDM")

    // Time: without the network, one decision is far under 50 ms, and 500 projects stay quick.
    ctx.managed = ManagedConfig()
    let t0 = Date()
    _ = Policy.decide(.deploy, project: "shop-web", ctx)
    let one = Date().timeIntervalSince(t0)
    check(one < 0.05, "policy time: one decision under 50 ms (\(Int(one * 1000)) ms)")
    let t1 = Date()
    var allowed = 0
    for i in 0..<500 where Policy.decide(.deploy, project: "project-\(i)", ctx).allowed { allowed += 1 }
    let many = Date().timeIntervalSince(t1)
    check(many < 2.0, "policy time: 500 projects in under 2 s (\(Int(many * 1000)) ms)")

    // The checklist for a company start, and CODEOWNERS
    let co = "# admins\n*.md @acme/writers\n/deploy-center.json @acme/admins @acme/sec\ndocs/ @acme/docs\n"
    check(AdminChecklist.owners(co, path: "deploy-center.json") == ["@acme/admins", "@acme/sec"], "codeowners: the line for the file")
    check(AdminChecklist.owners("* @acme/all\n*.md @x\n", path: "deploy-center.json") == ["@acme/all"], "codeowners: * covers it")
    check(AdminChecklist.owners("*.md @x\ndocs/ @y\n", path: "deploy-center.json") == nil, "codeowners: no line for it")
    check(AdminChecklist.owners("/deploy-center.json @a\n/deploy-center.json\n", path: "deploy-center.json") == [], "codeowners: the last line wins, even without owners")
    check(AdminChecklist.warning(codeowners: co, path: "deploy-center.json") == nil && AdminChecklist.warning(codeowners: nil, path: "deploy-center.json") != nil
          && AdminChecklist.warning(codeowners: "/deploy-center.json\n", path: "deploy-center.json") != nil, "codeowners: a warning without an owner")
    var ci = AdminChecklist.Input()
    let empty = AdminChecklist.items(ci)
    check(empty.first { $0.id == "team" }?.ok == false && empty.first { $0.id == "branch" }?.ok == nil && AdminChecklist.score(empty).done == 0, "checklist: nothing set up")
    ci.managed = ManagedConfig.read(["organizationName": "Acme", "role": "deployer"]); ci.teamPath = "deploy-center.json"; ci.approvalsSomewhere = true
    ci.observers = 1; ci.branchProtected = true; ci.codeowners = co; ci.auditEntries = 4
    let full = AdminChecklist.items(ci)
    check(AdminChecklist.score(full) == (7, 7) && full.first?.en.contains("Acme") == true, "checklist: all done \(full.filter { $0.ok != true }.map(\.id))")
    ci.auditChainOK = false
    check(AdminChecklist.items(ci).first { $0.id == "audit" }?.ok == false, "checklist: a broken audit chain")

    // The page "Policy": the rules in force and the answer to "what if I deploy now?"
    var pi = DeployGate.Input(kind: .deploy, project: "shop", sha: "abc", managed: ManagedConfig.read(
        ["requireApprovals": 2, "readOnlyProjects": ["shop"], "allowedDeployTargets": ["preview"], "workHours": "mon-fri 08:00-18:00",
         "freezeCalendar": ["2026-12-20/2027-01-02"]]))
    pi.team = .found(Data(#"{"approvals": 1}"#.utf8))
    let inForce = PolicyPreview.inForce(pi, shown: "shop")
    check(inForce.note == nil && inForce.lines.contains { $0.hasPrefix("· [team] ") } && inForce.lines.filter { $0.hasPrefix("· [MDM] ") }.count >= 4,
          "policy page: the team's and the MDM's rules, each with its source")
    check(!inForce.lines.contains { $0.contains("shop") }, "policy page: no title line")
    pi.team = .none
    let none = PolicyPreview.inForce(pi, shown: "shop")
    check(none.note != nil && !none.lines.contains { $0.contains("approvals: 0") }, "policy page: no team file is said, not shown as zero approvals")
    pi.team = .unreadable("offline")
    check(PolicyPreview.inForce(pi, shown: "shop").note?.contains("offline") == true, "policy page: an unreadable team file says why")
    pi.team = .found(Data(#"{"approvals": "two"}"#.utf8))
    check(PolicyPreview.inForce(pi, shown: "shop").note != nil, "policy page: errors in the team file are said")
    var hidden = DeployGate.Input(kind: .deploy, project: "secret-shop", sha: "abc", managed: ManagedConfig.read(["blockedProjects": ["secret-shop"]]))
    let masked = PolicyPreview.inForce(hidden, shown: "Atlas-214")
    let shared = PolicyPreview.shareText(masked, shown: "Atlas-214")
    check(!shared.contains("secret-shop") && shared.contains("Atlas-214") && !masked.drift.isEmpty, "policy page: a hidden name stays hidden in the shared text")
    let refused = PolicyPreview.simulation(blockers: ["secret-shop is blocked", "secret-shop is blocked"], gate: DeployGate.decide(hidden),
                                           project: "secret-shop", shown: "Atlas-214")
    check(!refused.wouldDeploy && !refused.reasons.contains { $0.contains("secret-shop") }
          && refused.reasons.filter { $0 == "Atlas-214 is blocked" }.count == 1, "simulation: refused, the name hidden, each reason once")
    hidden.managed = ManagedConfig()
    check(PolicyPreview.simulation(blockers: [], gate: DeployGate.decide(hidden), project: "secret-shop", shown: "Atlas-214").wouldDeploy,
          "simulation: nothing in the way")
}

