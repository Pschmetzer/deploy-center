// Checks of the enterprise logic that is not the policy itself: the snapshot's team block (version 2) and what widgets
// may show (shared/DeploySnapshotTeam.swift), which team rules a decision uses (ios/App/TeamSync.swift), the company
// notifications (ios/App/NoteEnterprise.swift) and the device hash of the audit log. Called from main.swift and
// ios/Tests/team-rules.sh (Linux too).

import Foundation

func runEnterpriseTests(fixtures: String) {
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }
    let now = at("2026-12-16T10:00:00Z")

    // Snapshot version 2: the team block, read by an old reader and an old file by the new one (1261–1263, 1265)
    var snap = DeploySnapshot(at: now, demo: false, waitingProjects: 1, waitingCommits: 3, waitingPRs: 1, building: 0, failed: 1,
                              saving: DeploySnapshot.Saving(before: 4, after: 1),
                              projects: [DeploySnapshot.Project(name: "shop-web", platform: "Vercel", status: .failed, commits: 1, prs: 0, since: now, message: "Fix checkout (OPS-1)", key: "Vercel/prj_1", account: "Client A"),
                                         DeploySnapshot.Project(name: "shop-api", platform: "Render", status: .waiting, commits: 2, prs: 1, since: now, message: "Add cache")])
    snap.language = "en" // the hidden names are "Projekt 1" on a German Mac
    snap.team = DeploySnapshot.Team(at: at("2026-12-16T09:30:00Z"), role: "deployer", freezeUntil: nil, windowOpen: true, window: "mon–thu 09:00–16:00",
                                    onCall: "dev-one", budgets: [.init(name: "web", spent: 80, limit: 100)],
                                    approvals: ["Vercel/prj_1": .init(have: 1, need: 2, pr: 12)], owners: ["Vercel/prj_1": .init(owner: "dev-one", costCenter: "CC-7")],
                                    savedMonth: 90, spentMonth: 40, hygiene: 82)
    let data = try! DeploySnapshot.encoder.encode(snap)
    check(DeploySnapshot.version == 2 && (try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: data)) == snap, "snapshot v2: the team block survives a write and a read")
    struct V1Reader: Decodable { let version: Int; let waitingProjects: Int; let failed: Int; let projects: [[String: AnyDecodable]] }
    struct AnyDecodable: Decodable { init(from decoder: Decoder) throws {} }
    let old = try? DeploySnapshot.decoder.decode(V1Reader.self, from: data)
    check(old?.waitingProjects == 1 && old?.failed == 1 && old?.projects.count == 2, "snapshot v2: a reader of version 1 reads it and skips the team block")
    let v1 = DeploySnapshot.read(URL(fileURLWithPath: fixtures + "/snapshot-v1.json"))
    check(v1 != nil && v1?.team == nil && v1?.widgetPolicy == nil, "snapshot v2: a file of version 1 reads with team == nil")
    check(snap.team!.fresh(at: now) && !snap.team!.fresh(at: at("2026-12-16T10:31:00Z")) && !snap.team!.fresh(at: at("2026-12-16T09:00:00Z")),
          "snapshot team: counts for an hour, not from the future")
    check(snap.team!.budgets!.first!.share == 0.8, "snapshot team: a budget's share")

    // The size cap: rows go, the team block stays (1264)
    var big = snap
    big.projects = (0..<400).map { DeploySnapshot.Project(name: "project-\($0)", platform: "Vercel", status: .waiting, commits: 1, prs: 0, since: now, message: String(repeating: "x", count: 200)) }
    let capped = big.capped()
    let size = capped.flatMap { try? DeploySnapshot.encoder.encode($0).count } ?? Int.max
    check(capped != nil && size <= DeploySnapshot.writeMaxBytes && capped!.team == snap.team && capped!.projects.count < 400 && capped!.projects.first?.name == "project-0",
          "snapshot cap: under 64 KB, rows cut from the end, the team block kept (\(capped?.projects.count ?? -1) rows)")
    check(snap.capped() == snap, "snapshot cap: a small snapshot stays as it is")
    var picker = big
    picker.catalog = [.init(key: "v/a", name: "a", platform: "Vercel")]
    check(picker.capped()?.catalog == picker.catalog, "snapshot cap: rows go before the picker's list")
    picker.catalog = (0..<2000).map { .init(key: "v/\($0)", name: "project-\($0)", platform: "Vercel") }
    check(picker.capped().map { $0.catalog == nil && $0.projects.count > 10 } ?? false, "snapshot cap: a picker list that is too large goes, and the rows fill the room")

    // What widgets may show (1241–1243)
    let hidden = snap.forWidgets(.init(hideNames: true))
    check(hidden.projects.map(\.name) == ["Project 1", "Project 2"] && hidden.projects.allSatisfy { $0.message == nil && $0.account == nil }
          && hidden.team?.owners == nil && hidden.team?.onCall == nil && hidden.failed == 1, "widget policy: names go, the counts stay")
    let noCost = snap.forWidgets(.init(hideCosts: true))
    check(noCost.saving == nil && noCost.team?.budgets == nil && noCost.team?.savedMonth == nil && noCost.projects.first?.name == "shop-web", "widget policy: costs go")
    check(snap.forWidgets(.init(hideCommits: true)).projects.allSatisfy { $0.message == nil }, "widget policy: commit messages go")
    let lock = snap.lockScreen()
    check(lock.projects.allSatisfy { $0.message == nil && $0.name.hasPrefix("Project") } && lock.saving == nil && lock.waitingProjects == 1, "widget policy: the lock screen shows numbers only")
    var managed = snap; managed.widgetPolicy = .init(hideNames: true, managed: true)
    check(managed.forWidgets(nil).projects.first?.name == "Project 1" && managed.lockScreen().widgetPolicy?.managed == true, "widget policy: the snapshot's own flags apply")
    check(snap.forWidgets(nil) == snap && !(DeploySnapshot.WidgetPolicy().redacted), "widget policy: nothing set, nothing hidden")

    // Which rules a decision uses (1266, 1272, 1273)
    check(TeamSync.pick(phoneAt: now, mac: snap.team, now: now) == .phone(now), "team sync: the phone's own reading comes first")
    check(TeamSync.pick(phoneAt: nil, mac: snap.team, now: now) == .mac(snap.team!.at), "team sync: the Mac's block while fresh")
    check(TeamSync.pick(phoneAt: nil, mac: snap.team, now: at("2026-12-16T11:00:00Z")) == .none, "team sync: an old Mac block is not used")
    check(TeamSync.teamAt(.mac(now)) == now && TeamSync.teamAt(.phone(now)) == nil, "team sync: the time for team.stale")
    let rules = TeamRules.rules(for: "shop-web", in: TeamRules.parse(Data(#"{"freeze": {"from": "2026-12-15", "to": "2026-12-17"}, "window": {"days": ["sat"]}}"#.utf8)))
    let diff = TeamSync.differences(mac: snap.team!, rules: rules, managedRole: .viewer, now: now)
    check(diff.count == 3, "team sync: freeze, window and role differ \(diff)")
    check(TeamSync.age(snap.team!, now: now).contains("30"), "team sync: the age in words")

    // Notifications (1245–1260)
    let counts = NoteEnterprise.text(.failed, count: 1, project: "shop-web", mode: "counts")
    check(counts.body == "1 failure" && !counts.body.contains("shop"), "notes: counts says 1 failure, no project name")
    check(NoteEnterprise.text(.failed, count: 1, project: "shop-web", mode: "full").body.contains("shop-web"), "notes: full names the project")
    check(!NoteEnterprise.text(.live, count: 3, project: "shop-web", mode: "none").body.contains("3"), "notes: none says only that something changed")
    let strict = ManagedConfig.read(["notificationPreview": "counts"])
    check(!NoteEnterprise.text(.approval, count: 2, project: "shop-web", user: "full", managed: strict).body.contains("shop-web"), "notes: the MDM's stricter preview wins")
    let failed = NoteEnterprise.masked(id: "failed:shop-web-1", mode: "counts")
    check(failed?.body == "1 failure" && NoteEnterprise.masked(id: "waiting:shop-web", mode: "counts")?.body == "1 project waits",
          "notes: a posted note under counts says how many of its kind")
    check(NoteEnterprise.masked(id: "failed:shop-web-1", mode: "none")?.body == NoteEnterprise.masked(id: "summary", mode: "counts")?.body
          && NoteEnterprise.masked(id: nil, mode: "none")?.body.contains("shop") == false && NoteEnterprise.masked(id: "failed:x", mode: "full") == nil,
          "notes: none and notes of no kind say only that something changed; full keeps the note")
    check(NoteEnterprise.summary("2 failed", mode: "counts") == "2 failed" && !NoteEnterprise.summary("2 failed", mode: "none").contains("2"),
          "notes: the summaries keep their numbers under counts, not under none")
    check(!NoteEnterprise.wanted(.budget, off: ["budget"]) && NoteEnterprise.wanted(.freeze, off: ["budget"]), "notes: a category turned off")
    let items = [NoteEnterprise.Item(category: .key, at: at("2026-12-16T08:00:00Z"), line: "GitHub key ends in 5 days"),
                 NoteEnterprise.Item(category: .budget, at: at("2026-12-16T09:00:00Z"), line: "web at 80 %"),
                 NoteEnterprise.Item(category: .key, at: at("2026-12-16T07:00:00Z"), line: "Render key 95 days old"),
                 NoteEnterprise.Item(category: .approval, at: at("2026-12-16T09:30:00Z"), line: "shop-web waits"),
                 NoteEnterprise.Item(category: .freeze, at: at("2026-12-17T08:00:00Z"), line: "Freeze starts")]
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let ds = NoteEnterprise.bundle(items, calendar: utc)
    check(ds.map { "\($0.day) \($0.category.rawValue) \($0.count)" } == ["2026-12-16 approval 1", "2026-12-16 key 2", "2026-12-16 budget 1", "2026-12-17 freeze 1"]
          && ds[1].lines.first == "Render key 95 days old", "notes digest: by day and category, oldest first")
    let r = NoteEnterprise.route(items, daily: true, off: ["freeze"])
    check(r.now.map(\.category) == [.approval] && r.digest.count == 3, "notes digest: approvals at once, the rest for the digest, freezes off")
    check(NoteEnterprise.route(items, daily: false, off: []).now.count == 5, "notes digest: without the digest, all at once")
    check(NoteEnterprise.digestText(ds).contains("Keys: 2"), "notes digest: the text")
    check(NoteEnterprise.nextDigest(after: at("2026-12-16T10:00:00Z"), hour: 9, calendar: utc) == at("2026-12-17T09:00:00Z"), "notes digest: the next 9:00")
    let end = at("2026-12-16T10:10:00Z")
    check(NoteEnterprise.handover(shiftEnd: end, openIncidents: 2, now: now)?.body.contains("2 incidents") == true
          && NoteEnterprise.handover(shiftEnd: end, openIncidents: 0, now: now) == nil
          && NoteEnterprise.handover(shiftEnd: end.addingTimeInterval(3600), openIncidents: 1, now: now) == nil, "notes: hand-over at the end of on call")
    let m1 = ManagedConfig.read(["allowDeployFromPhone": true, "organizationName": "Acme"])
    let m2 = ManagedConfig.read(["allowDeployFromPhone": false, "organizationName": "Acme"])
    check(NoteEnterprise.policyChanged(last: nil, now: m1) == nil && NoteEnterprise.policyChanged(last: NoteEnterprise.fingerprint(m1), now: m1) == nil
          && NoteEnterprise.policyChanged(last: NoteEnterprise.fingerprint(m1), now: m2)?.body.contains("Acme") == true, "notes: once when the policy changed")
    check(NoteEnterprise.fingerprint(ManagedConfig.read(["organizationName": "A"])) == NoteEnterprise.fingerprint(ManagedConfig.read(["organizationName": "B"])),
          "notes: the fingerprint holds no names")
    check(NoteEnterprise.silenced(account: "Client A", ended: ["Client A"]) && !NoteEnterprise.silenced(account: nil, ended: ["Client A"]), "notes: an ended client account is silent")
    let rows = [NoteEnterprise.Row(key: "a", owner: "Dev-One", failed: true, waiting: false), NoteEnterprise.Row(key: "b", owner: "dev-two", failed: true, waiting: false),
                NoteEnterprise.Row(key: "c", owner: "dev-one", failed: false, waiting: true)]
    check(NoteEnterprise.badge(rows, me: "dev-one", ownOnly: true) == 1 && NoteEnterprise.badge(rows, me: "dev-one", ownOnly: false) == 2
          && NoteEnterprise.badge(rows, me: nil, ownOnly: true) == 2 && NoteEnterprise.badge(rows, me: "dev-one", ownOnly: true, waiting: true) == 2,
          "notes badge: own projects only, all without a login")
    check(NoteEnterprise.Category.allCases.allSatisfy { !$0.label.isEmpty }, "notes: every category has a label")

    // The audit log's device hash (1279)
    let h = AuditLog.deviceHash(installID: "install-1")
    check(h.count == 12 && h == AuditLog.deviceHash(installID: "install-1") && h != AuditLog.deviceHash(installID: "install-2"), "audit device: stable, 12 hex digits, one per install")
    var e = AuditLog.Entry(at: now, event: .note, platform: "iPhone", name: "", detail: "x"); e.device = h
    check(AuditLog.line(e, prevLine: nil)?.contains("\"device\":\"\(h)\"") == true, "audit device: written into the line")
    e.device = ""
    check(AuditLog.line(e, prevLine: nil)?.contains("device") == false, "audit device: left out when not set")
}
