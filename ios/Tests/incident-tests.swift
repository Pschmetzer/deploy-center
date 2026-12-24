// Checks of ios/App/Incident.swift and ios/App/TeamLinks.swift: the incident timeline and its numbers, the texts to share, the last
// good deploy, "on call" and the links of deploy-center.json. Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runIncidentTests(fixtures: String) {
    let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    let utc = TimeZone(identifier: "UTC")!
    // Severity words
    check(Severity.parse("sev1") == .sev1 && Severity.parse("SEV-2") == .sev2 && Severity.parse("P3") == .sev3 && Severity.parse("4") == .sev4, "incident: severities read in the usual spellings")
    check(Severity.parse("sev5") == nil && Severity.parse("high") == nil, "incident: an unknown severity is not guessed")
    check(Severity.sev2.meaning([.sev2: "Checkout broken"]) == "Checkout broken" && Severity.sev3.meaning([:]) == Severity.sev3.meaning, "incident: the team's words win")

    // Start: detected from the failure, the last good deploy, the host outage
    var i = Incident.start(project: "Vercel/prj_1", name: "shop-web", platform: "Vercel", failedAt: t0, noteAt: t0 + 60,
                           lastGood: .init(id: "dpl_9", sha: "abcdef1234", title: "Fix cart", at: t0 - 3600), providerOutage: false, now: t0 + 300)
    check(i.open && i.detectedAt == t0 + 60 && i.events.map(\.kind) == [.detected, .started], "incident: started with the failure on its timeline")
    check(i.mtta == 240, "incident: MTTA is from the failure note to the start")
    check(i.events[1].text.contains("abcdef1"), "incident: the start names the last good commit")
    i.setSeverity(.sev1, at: t0 + 360)
    i.setSeverity(.sev1, at: t0 + 370)
    check(i.events.filter { $0.kind == .severity }.count == 1 && i.suggestsFreeze, "incident: a SEV1 suggests a freeze; the same severity twice is one line")
    i.add(.rollback, "To abcdef1", at: t0 + 400)
    i.add(.note, "token=abcd1234efgh5678ijkl9012mnop\nsecond line", at: t0 + 420)
    let noteText = i.events.last?.text ?? ""
    check(!noteText.contains("abcd1234efgh5678ijkl9012mnop") && !noteText.contains("\n"), "incident: a note is masked and one line")
    check(i.escalation(now: t0 + 60 + 25 * 60) == "shop-web has been failing for 25 min (SEV1), rolled back.", "incident: the escalation text")
    check(i.escalation(now: t0 + 60 + 25 * 60, rollbackRunning: true, hideName: true).hasPrefix("a project has been failing for 25 min (SEV1), rollback is running"),
          "incident: the escalation text without the name, with a running rollback")
    let chained = Incident.start(project: "Vercel/prj_1", name: "shop-web", platform: "Vercel", failedAt: t0, noteAt: nil, lastGood: nil,
                                 providerOutage: false, chain: ["dev-one", " ", "dev\ntwo"], now: t0 + 60)
    check(chained.chain == ["dev-one", "dev two"] && chained.escalation(now: t0 + 60).hasSuffix(". Escalation: dev-one → dev two"), "incident: the escalation chain is in the text")
    check(chained.postmortem(timeZone: utc).contains("- Escalation chain: dev-one → dev two\n"), "incident: the chain is in the postmortem template")
    check(!chained.escalation(now: t0 + 60, hideName: true).contains("dev-one") && !chained.postmortem(hideName: true).contains("dev-one"), "incident: hidden names hide the chain")
    check(i.chain == nil && !i.postmortem().contains("Escalation chain"), "incident: no chain, no line")
    let team = TeamLinks.parse(Data(#"{"escalation":["lead"],"projects":{"shop-web":{"escalation":["dev-one"]}}}"#.utf8))
    check(team.escalation(for: "shop-web") == ["dev-one"] && team.escalation(for: "blog") == ["lead"], "incident: the project's own chain before the file's")
    check(TeamLinks.parse(Data("nope".utf8)).escalation(for: "x").isEmpty, "incident: an unreadable file has no chain")
    check(!i.overdue(now: t0 + 3600) && i.overdue(now: t0 + 300 + 25 * 3600), "incident: open over a day is overdue")
    i.draft(impact: "Checkout down", cause: "env")
    check(i.open && i.impact == "Checkout down" && i.cause == "env", "incident: impact and cause are kept while it is open")
    i.end(impact: "Checkout down for all", cause: "A missing env var", at: t0 + 60 + 35 * 60)
    check(!i.open && i.mttr == 35 * 60 && !i.suggestsFreeze, "incident: ended, MTTR from the failure, no freeze suggested any more")
    i.add(.rollback, "late", at: t0 + 9999)
    check(i.events.last?.kind == .ended, "incident: nothing but notes after the end")
    i.end(impact: "again", cause: "", at: t0 + 99_999)
    i.draft(impact: "later", cause: "")
    check(i.impact == "Checkout down for all", "incident: ending twice keeps the first end")
    let sum = i.summary(timeZone: utc)
    check(sum.hasPrefix("Incident: shop-web · SEV1\nDuration: 35 min") && sum.contains("Impact: Checkout down for all") && sum.contains("Likely cause: A missing env var"),
          "incident: the summary has duration, impact and cause")
    check(sum.contains("- 04:26 Detected") && sum.contains("Rollback: To abcdef1"), "incident: the summary's timeline in order, with times")
    let pm = i.postmortem(timeZone: utc)
    for h in ["# Postmortem: shop-web", "- Date: 2026-12-23", "- Rolled back: yes", "## What happened", "## Impact (who, how long)", "## Timeline", "## Root cause",
              "## What went well / what did not", "## Follow-ups (owner, date)"] {
        check(pm.contains(h), "incident: postmortem has \(h)")
    }
    check(pm.contains("Blameless"), "incident: the postmortem says it is blameless")
    // The CLI writes the same headings (lib/x-incident.sh).
    if let cli = try? String(contentsOfFile: fixtures + "/../../../lib/x-incident.sh", encoding: .utf8) {
        for h in ["## What happened", "## Impact (who, how long)", "## Timeline", "## Root cause", "## What went well / what did not", "## Follow-ups (owner, date)"] {
            check(cli.contains(h), "incident: lib/x-incident.sh has the heading \(h)")
        }
    } else { check(false, "incident: lib/x-incident.sh is readable") }
    check(Incident.statusText(.investigating, service: "Shop").contains("investigating problems with Shop")
          && Incident.statusText(.resolved).contains("our service"), "incident: status page drafts")
    var o = Incident.start(project: "Render/srv_1", name: "api", platform: "Render", failedAt: nil, noteAt: nil, lastGood: nil, providerOutage: true, now: t0)
    check(o.providerOutage && o.events.map(\.kind) == [.started, .providerOutage] && o.mtta == nil, "incident: a host outage is on the timeline; no failure time, no MTTA")
    check(o.summary(now: t0 + 600).contains("Likely cause: Render outage"), "incident: the host outage is the likely cause when none is given")
    o.end(impact: "", cause: "", at: t0 + 600)

    // Numbers
    let n = IncidentStats.of([i, o, Incident.start(project: "x", name: "x", platform: "Vercel", failedAt: t0, noteAt: t0 + 120, lastGood: nil, providerOutage: false, now: t0 + 240)])
    check(n.count == 3 && n.open == 1 && n.mtta == 180 && n.mttr == (35 * 60 + 600) / 2, "incident: medians of MTTA and MTTR")
    check(IncidentStats.line(n) == "Incidents: 3 (1 open) · MTTA 3 min · MTTR 23 min", "incident: the report line")
    check(IncidentStats.line(IncidentStats.of([])) == nil && IncidentStats.of([i], since: t0 + 1000).count == 0, "incident: none, no line; since filters")
    check(Incident.minutes(90 * 60) == "1 h 30 min" && Incident.minutes(120 * 60) == "2 h", "incident: hours and minutes")

    // The last good deploy
    let recs: [Incident.Candidate] = [
        .init(id: "d4", state: "ERROR", at: t0, current: false),
        .init(id: "d3", state: "READY", at: t0 - 100, current: true),
        .init(id: "d2", state: "CANCELED", at: t0 - 200, current: false),
        .init(id: "d1", state: "READY", at: t0 - 40 * 86_400, current: false, sha: "111"),
    ]
    check(Incident.lastGood(recs, now: t0)?.id == "d1", "last good: READY, not the live one")
    check(Incident.lastGood(recs, maxAgeDays: 30, now: t0) == nil, "last good: not older than the policy")
    check(Incident.lastGood([.init(id: "r", state: "live", at: nil, current: false)], now: t0)?.id == "r", "last good: Render's live counts")

    // Store
    let d = UserDefaults(suiteName: "incident-tests")!
    d.removePersistentDomain(forName: "incident-tests")
    var fresh = i; fresh.id = "a"
    var open1 = o; open1.id = "b"; open1.endedAt = nil; open1.startedAt = t0
    IncidentStore.save([fresh, open1], d)
    check(IncidentStore.all(d).count == 2 && IncidentStore.openOne(for: "Render/srv_1", d)?.id == "b", "store: kept and found")
    IncidentStore.record(.redeploy, project: "Render/srv_1", text: "x", at: t0 + 5, d)
    IncidentStore.record(.redeploy, project: "Vercel/prj_1", text: "x", at: t0 + 5, d)
    check(IncidentStore.all(d).first { $0.id == "b" }?.events.last?.kind == .redeploy && IncidentStore.all(d).first { $0.id == "a" }?.events.last?.kind == .ended,
          "store: an action is recorded on the open incident only")
    check(IncidentStore.dueReminders(now: t0 + 25 * 3600, d).map(\.id) == ["b"], "store: an open incident over a day is due")
    if let b = IncidentStore.all(d).first(where: { $0.id == "b" }) { IncidentStore.markReminded(b, now: t0 + 25 * 3600, d) }
    check(IncidentStore.dueReminders(now: t0 + 25 * 3600, d).isEmpty, "store: reminded once a day")
    var many: [Incident] = []
    for k in 0..<60 { var x = i; x.id = "c\(k)"; x.startedAt = t0 + Double(k); many.append(x) }
    many.append(open1)
    IncidentStore.save(many, d)
    check(IncidentStore.all(d).count == IncidentStore.keep && IncidentStore.all(d).contains { $0.id == "b" }, "store: at most 50, open ones kept")
    d.removePersistentDomain(forName: "incident-tests")

    // On call
    check(OnCallMode.wanted(kind: "failed", production: true, onCall: true, usual: false), "on call: a production failure comes through a mute")
    check(!OnCallMode.wanted(kind: "failed", production: false, onCall: true, usual: false), "on call: a preview failure keeps the rules")
    check(!OnCallMode.wanted(kind: "waiting", production: true, onCall: true, usual: false), "on call: other notes keep the rules")
    check(!OnCallMode.wanted(kind: "failed", production: true, onCall: false, usual: false), "on call off: the usual rules")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = utc
    check(OnCallMode.defaultEnd(feedUntil: "2026-12-28", now: t0, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9)),
          "on call: until the Mac's rota hands over, at 9:00")
    check(OnCallMode.defaultEnd(feedUntil: nil, now: t0) == t0 + 86_400 && OnCallMode.defaultEnd(feedUntil: "2020-01-01", now: t0) == t0 + 86_400,
          "on call: else for a day")
    let od = UserDefaults(suiteName: "oncall-tests")!
    OnCallMode.set(until: t0 + 10, od)
    check(OnCallMode.active(now: t0, od) && !OnCallMode.active(now: t0 + 11, od), "on call: ends by itself")
    od.removePersistentDomain(forName: "oncall-tests")
}

func runTeamLinksTests(fixtures: String) {
    func read(_ s: String, hosts: [String]? = nil) -> TeamLinks.File { TeamLinks.parse(Data(s.utf8), allowedHosts: hosts) }
    let f = read(#"{"runbookUrl":"https://wiki.example.com/runbooks/web","incidentUrl":"https://example.pagerduty.com/services/X1", "projects":{"shop-web":{"runbookUrl":"https://wiki.example.com/runbooks/shop","contactUrl":"https://crm.example.com/c/1"}}, "severities":{"sev1":"Shop down","sev2":"Checkout slow"}}"#)
    check(f.problems.isEmpty, "links: a good file has no problems \(f.problems)")
    check(f.links(for: "shop-web")[.runbook]?.absoluteString == "https://wiki.example.com/runbooks/shop"
          && f.links(for: "shop-web")[.incident] != nil && f.links(for: "other")[.contact] == nil, "links: the project's own first, then the file's")
    check(f.links(for: "shop-web").ordered.map(\.kind) == [.runbook, .incident, .contact], "links: runbook first")
    check(f.severities[.sev1] == "Shop down" && f.severities[.sev3] == nil, "links: the team's severities")
    let bad = read(#"{"runbookUrl":"http://wiki.example.com","monitoringUrl":"javascript:alert(1)","dashboardUrl":"https://user:pw@grafana.example.com", "contactUrl":7,"severities":{"p1":"x","sev2":""}}"#)
    check(bad.defaults.urls.isEmpty, "links: http, javascript:, a password and a number are not taken")
    check(bad.problems.contains("runbookUrl: must start with https://") && bad.problems.contains("dashboardUrl: must not carry a user or password")
          && bad.problems.contains("contactUrl: must be a text") && bad.problems.contains("severities.p1: use sev1 to sev4")
          && bad.problems.contains("severities.sev2: a text of 1 to 200 characters"), "links: each problem is named \(bad.problems)")
    let long = read("{\"runbookUrl\":\"https://example.com/" + String(repeating: "a", count: 600) + "\"}")
    check(long.problems == ["runbookUrl: longer than 500 characters"], "links: at most 500 characters")
    let mdm = read(#"{"runbookUrl":"https://wiki.example.com/r","monitoringUrl":"https://evil.example.net/r","dashboardUrl":"https://grafana.example.com"}"#,
                   hosts: ["wiki.example.com", "*.example.com"])
    check(mdm.defaults[.runbook] != nil && mdm.defaults[.dashboard] != nil && mdm.defaults[.monitoring] == nil
          && mdm.problems == ["monitoringUrl: evil.example.net is not one of the hosts your organization allows"], "links: only the MDM's hosts")
    check(TeamLinks.isHostPattern("*.example.com") && TeamLinks.isHostPattern("a-b.example.co") && !TeamLinks.isHostPattern("example")
          && !TeamLinks.isHostPattern("exa mple.com") && !TeamLinks.isHostPattern("-x.example.com"), "links: host patterns")
    check(!TeamLinks.hostAllowed("example.com.evil.net", ["*.example.com"]) && TeamLinks.hostAllowed("a.example.com", ["*.example.com"]), "links: a wildcard matches a sub-domain only")
    check(TeamLinks.Kind.runbook.cliWord == "runbook" && TeamLinks.Kind.contact.cliWord == "contact", "links: the CLI's words")
    // The shared fixture lib/team.sh checks too (tests/team-tests.sh).
    if let data = FileManager.default.contents(atPath: fixtures + "/team-links.json") {
        let shared = TeamLinks.parse(data)
        check(shared.problems.isEmpty && shared.links(for: "shop-web")[.runbook] != nil && shared.severities.count == 4, "links: the shared fixture reads")
    } else { check(false, "links: ios/Tests/fixtures/team-links.json is there") }
    let m = ManagedConfig.read(["allowedLinkHosts": ["wiki.example.com", "bad host"]])
    check(m.allowedLinkHosts == nil && m.problems.contains { $0.hasPrefix("allowedLinkHosts:") }, "links: a bad MDM host list is refused, not half taken")
    check(ManagedConfig.read(["allowedLinkHosts": ["Wiki.Example.com"]]).allowedLinkHosts == ["wiki.example.com"], "links: MDM hosts in lower case")
}
