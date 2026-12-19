// Checks of the managed keys added for IDEEN-74 E (ManagedConfig.swift), the freezes of every source (Freeze.swift),
// the policy check (PolicyCheck.swift) and the MDM profiles in ios/Tests/fixtures/managed. Called from main.swift and
// ios/Tests/team-rules.sh (also on Linux).

import Foundation

func managedProfile(_ fixtures: String, _ name: String) -> [String: Any]? {
    guard let d = FileManager.default.contents(atPath: fixtures + "/managed/" + name) else { return nil }
    return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
}

func runManagedMoreTests(fixtures: String) {
    let utc = TimeZone(identifier: "UTC")!
    func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    // The new keys
    let c = ManagedConfig.read([
        "allowShareSheet": false, "allowWidgetsDetails": false, "allowLiveActivities": false, "allowQRLink": false,
        "renderOwnerIds": ["tea-acme"], "teamFileRepo": "acme/deploy-rules", "auditRetentionDays": 365, "auditLogLocked": true,
        "supportEmail": "it@example.com", "githubFineGrainedOnly": true, "workHours": "mon-fri 08:00-18:00",
        "timeZone": "Europe/Berlin", "jailbreakPolicy": "Block", "minimumOSVersion": "17.5", "screenshotProtection": true,
        "managedPasteboard": true, "feedbackDisabled": true, "allowedDeployTargets": ["preview"], "readOnlyProjects": ["*-prod", "billing"],
        "requireApprovals": 2, "freezeCalendar": ["2026-12-20/2027-01-02", "2027-03-01T18:00/2027-03-02T06:00"],
    ])
    check(c.problems.isEmpty && c.unknown.isEmpty, "managed+: the new keys read without problems \(c.problems)")
    check(c.teamFileRepo == "acme/deploy-rules" && c.renderOwnerIds == ["tea-acme"] && c.auditRetentionDays == 365 && c.auditLogLocked == true,
          "managed+: team file repo, Render owners, audit")
    check(c.jailbreakPolicy == "block" && c.allowedDeployTargets == ["preview"] && c.requireApprovals == 2, "managed+: lower case where it is ours")
    check(c.workHours == TeamRules.Window(days: ["mon", "tue", "wed", "thu", "fri"], from: "08:00", to: "18:00", tz: "Europe/Berlin", dates: nil),
          "managed+: work hours with the zone")
    check(c.freezeCalendar?.count == 2 && c.freezeCalendar?.first?.tz == "Europe/Berlin", "managed+: the freeze calendar in the zone")
    check(c.supportLink?.absoluteString == "mailto:it@example.com", "managed+: the support e-mail is the help link without a support URL")
    check(!c.shareSheet(user: true) && !c.widgetDetails(user: true) && !c.liveActivities(user: true) && c.screenshotGuard(user: false),
          "managed+: share sheet, widget details, Live Activities off; screenshot protection on")
    check(c.approvals(team: 1) == 2 && c.approvals(team: 3) == 3 && c.auditDays(user: 30) == 365 && c.auditDays(user: 400) == 400,
          "managed+: approvals and audit days only go up")
    check(c.refusal(.linkQR) != nil && c.refusal(.share) != nil && c.refusal(.feedback) != nil && ManagedConfig().refusal(.share) == nil,
          "managed+: QR link, share and feedback refused")

    // Work hours as text
    check(ManagedConfig.workHours("08:00-18:00")?.days == nil, "managed+: work hours without days are every day")
    check(ManagedConfig.workHours("fri-mon 22:00-02:00")?.days == ["mon", "fri", "sat", "sun"], "managed+: a day range over the weekend")
    check(ManagedConfig.workHours("mon,wed 9:00-17:00") == nil && ManagedConfig.workHours("someday 08:00-18:00") == nil
          && ManagedConfig.workHours("mon-fri 08:00") == nil, "managed+: work hours that cannot be read")

    // Patterns as the roles read them
    check(ManagedConfig.matches("Shop-Web", ["shop-*"]) && ManagedConfig.matches("api-prod", ["*-prod"]) && ManagedConfig.matches("x", ["*"])
          && !ManagedConfig.matches("api-preview", ["*-prod"]), "managed+: patterns exact, prefix, suffix, all")
    check(c.readOnly("api-prod") && c.refusal(.deploy, project: "api-prod", target: "preview") != nil && c.refusal(.rollback, project: "billing") != nil,
          "managed+: read-only projects are neither deployed nor rolled back")

    // Targets, work hours, freeze
    check(c.refusal(.deploy, project: "web", target: "preview") == nil, "managed+: a preview is allowed")
    check(c.refusal(.deploy, project: "web")?.contains("preview") == true, "managed+: production refused when only previews are allowed")
    var hours = ManagedConfig.read(["workHours": "mon-fri 08:00-18:00", "timeZone": "Europe/Berlin", "freezeCalendar": ["2026-12-20/2027-01-02"]])
    let tue10 = at("2027-01-05T09:00:00Z")   // 10:00 in Berlin, a Tuesday
    let tue19 = at("2027-01-05T18:30:00Z")   // 19:30 in Berlin
    check(hours.refusal(.deploy, project: "web", now: tue10) == nil, "managed+: inside the work hours")
    check(hours.refusal(.deploy, project: "web", now: tue19) != nil, "managed+: after the work hours")
    check(hours.refusal(.deploy, project: "web", target: "preview", now: tue19) == nil, "managed+: work hours hold for production only")
    check(hours.refusal(.rollback, project: "web", now: tue19) == nil, "managed+: a rollback is the way back, also after hours")
    hours.workHours = nil
    let dec31 = at("2026-12-31T10:00:00Z")
    check(hours.refusal(.deploy, project: "web", now: dec31)?.contains("Freeze") == true, "managed+: the year-end freeze refuses production")
    check(hours.refusal(.deploy, project: "web", now: dec31, breakGlassReason: "Payment outage, ticket 4711") == nil, "managed+: a break glass passes the freeze")
    check(hours.refusal(.deploy, project: "web", now: dec31, breakGlassReason: "x") != nil, "managed+: a break glass needs a real reason")
    check(hours.refusal(.deploy, project: "web", now: at("2027-01-02T22:59:00Z")) != nil
          && hours.refusal(.deploy, project: "web", now: at("2027-01-02T23:00:00Z")) == nil, "managed+: the freeze ends after its last day in its zone")

    // Freeze timeline
    let mdm = [TeamRules.Freeze(from: "2026-12-20", to: "2026-12-27", reason: "year end", tz: "UTC")]
    let team = [TeamRules.Freeze(from: "2026-12-27 12:00", to: "2027-01-02 08:00", reason: nil, tz: "UTC"),
                TeamRules.Freeze(from: "2027-02-01", to: "2027-02-01", reason: nil, tz: "Mars/Olympus")]
    let now = at("2026-12-21T12:00:00Z")
    let tl = Freeze.timeline(mdm: mdm, team: team, macUntil: at("2026-12-21T18:00:00Z"), now: now)
    check(tl.unreadable == 1, "freeze: a span in an unknown zone is counted as unreadable")
    check(tl.spans.count == 1 && tl.spans[0].end == at("2027-01-02T08:01:00Z") && tl.spans[0].sources == [.mdm, .mac, .team] && tl.spans[0].reason == "year end",
          "freeze: overlapping spans of three sources become one, to the last minute")
    check(Freeze.check(target: "production", spans: tl.spans, unreadable: 1, now: at("2027-03-01T00:00:00Z"), zone: utc) != .open,
          "freeze: an unreadable freeze closes production (fail closed)")
    check(Freeze.check(target: "preview", spans: tl.spans, unreadable: 1, now: now) == .open, "freeze: previews are free")
    let ok = Freeze.timeline(mdm: mdm, team: [], macUntil: at("2026-12-01T00:00:00Z"), now: now)
    check(ok.spans.count == 1 && ok.spans[0].sources == [.mdm], "freeze: a Mac freeze in the past is gone")
    check(Freeze.active(ok.spans, now: at("2026-12-28T00:00:00Z")) == nil && Freeze.active(ok.spans, now: at("2026-12-27T23:59:59Z")) != nil,
          "freeze: a whole day ends at midnight")
    check(Freeze.next(ok.spans, now: at("2026-12-01T00:00:00Z"))?.start == at("2026-12-20T00:00:00Z"), "freeze: the next one")
    check(Freeze.check(target: "production", spans: ok.spans, unreadable: 0, now: at("2026-12-22T00:00:00Z"), breakGlassReason: "Payment outage now") == .breakGlass,
          "freeze: a break glass is its own verdict (logged)")
    check(Freeze.date("2026-02-30", utc, end: false) == nil && Freeze.date("2026-12-24 18:00", utc, end: true) == at("2026-12-24T18:01:00Z"),
          "freeze: no 30 February; a time ends after its minute")
    let banner = Freeze.banner(tl.spans[0], now: now, zone: utc)
    check(banner.contains("Freeze until") && banner.contains("year end") && banner.contains("the Mac"), "freeze: the banner names the end, sources and reason")
    check(ManagedConfig.read(["freezeCalendar": ["2027-01-02/2026-12-20"]]).problems.count == 1
          && ManagedConfig.read(["freezeCalendar": ["2026-12-20/2027-01-02T08:00"]]).problems.count == 1, "freeze: backwards or mixed spans are named")

    // The effective value and its source
    typealias M = ManagedConfig
    check(M.effective(managedOn: true, user: false, standard: false) == .init(value: true, source: .managed), "effective: the MDM's lock over the person's off")
    check(M.effective(managedOn: false, user: true, standard: false) == .init(value: true, source: .user), "effective: MDM false does not loosen")
    check(M.effective(managedOn: false, user: nil, standard: false) == .init(value: false, source: .standard), "effective: MDM false holds nobody back")
    check(M.effective(managedOn: nil, user: nil, standard: true).source == .standard, "effective: nothing set is the standard")
    check(M.effective(managedOff: false, user: true, standard: true).locked, "effective: Spotlight off by the MDM is locked")
    let grace = M.effective(managed: 1, user: 5, standard: 0, loosest: 60) { $0 < $1 }
    check(grace == .init(value: 1, source: .managed), "effective: the shorter grace of the MDM")
    check(M.effective(managed: 10, user: 5, standard: 0, loosest: 60) { $0 < $1 }.source == .user, "effective: a shorter grace of the person stays theirs")

    // OS versions
    let os = ManagedConfig.read(["minimumOSVersion": "17.5"])
    check(!os.osOK("17.4.1") && os.osOK("17.5") && os.osOK("17.5.0") && os.osOK("18") && !os.osOK("iOS"), "managed+: 17.4.1 is below 17.5")
    check(ManagedConfig.osVersion("17") == [17, 0, 0] && ManagedConfig.osVersion("17.") == nil, "managed+: OS version numbers")

    // Wrong values of the new keys
    let bad = ManagedConfig.read(["teamFileRepo": "no-slash", "supportEmail": "not an address", "timeZone": "Mars/Olympus", "workHours": "always",
                                  "jailbreakPolicy": "ignore", "minimumOSVersion": "seventeen", "allowedDeployTargets": ["staging"], "requireApprovals": 9,
                                  "screenshotProtection": "on"])
    check(bad.problems.count == 9 && bad.isManaged, "managed+: each wrong new value is named (\(bad.problems.count): \(bad.problems))")

    // The policy check
    let strict = ManagedConfig.read(["minimumAppVersion": "1.4", "minimumOSVersion": "17.5", "keyMaxAgeDays": 90, "jailbreakPolicy": "block",
                                     "githubFineGrainedOnly": true, "allowedProviders": ["vercel", "github"], "biometricsOnly": true,
                                     "requireAppLock": true, "vercelTeamIds": ["team_acme"], "role": "nobody"])
    var st = PolicyCheck.State(appVersion: "1.3", osVersion: "17.4.1", keyAgeDays: ["vercel": 120, "render": 3], hasPasscode: false, hasBiometrics: false,
                               jailbreakSuspect: true, appLockOn: false, githubFineGrained: false, auditChainOK: false, vercelTeams: ["team_acme", "team_x"])
    let v = PolicyCheck.run(strict, st)
    check(PolicyCheck.codes(of: v) == PolicyCheck.codes.map(\.code), "policy: every code fires once on a bad phone \(PolicyCheck.codes(of: v))")
    check(PolicyCheck.blocks(v) && PolicyCheck.banner(v)?.code == "DC-P001", "policy: a block wins the banner")
    check(v.first { $0.code == "DC-P003" }?.text.contains("120") == true, "policy: the old key's age is named")
    st = PolicyCheck.State(appVersion: "1.4", osVersion: "17.5", keyAgeDays: ["vercel": 10], hasPasscode: true, hasBiometrics: true,
                           jailbreakSuspect: false, appLockOn: true, githubFineGrained: true, auditChainOK: true, vercelTeams: ["team_acme"])
    check(PolicyCheck.run(ManagedConfig.read(["minimumAppVersion": "1.4", "keyMaxAgeDays": 90]), st).isEmpty, "policy: a good phone has no violation")
    check(PolicyCheck.run(ManagedConfig(), PolicyCheck.State(appVersion: "1.0")).isEmpty, "policy: unknown state is no violation")
    let warnOnly = PolicyCheck.run(ManagedConfig.read(["jailbreakPolicy": "warn"]), PolicyCheck.State(appVersion: "1.0", jailbreakSuspect: true))
    check(!PolicyCheck.blocks(warnOnly) && warnOnly.map(\.code) == ["DC-P005"], "policy: a jailbreak only warns with warn")
    check(PolicyCheck.fineGrained(githubKey: "github_pat_11AB") == true && PolicyCheck.fineGrained(githubKey: "ghp_x") == false
          && PolicyCheck.fineGrained(githubKey: "abc") == nil, "policy: classic and fine-grained GitHub tokens")

    // The MDM profiles of the fixtures: strict, loose, broken
    if let s = managedProfile(fixtures, "strict.plist") {
        let m = ManagedConfig.read(s)
        check(m.problems.isEmpty && m.unknown.isEmpty && m.role == .deployer && m.requireAppLock == true, "fixtures managed: strict reads clean")
        check(m.refusal(.deploy, project: "billing") != nil, "fixtures managed: strict blocks billing")
    } else { check(false, "fixtures managed: strict.plist missing") }
    if let s = managedProfile(fixtures, "loose.plist") {
        let m = ManagedConfig.read(s)
        check(m.problems.isEmpty && m.refusal(.deploy, project: "billing") == nil && !m.appLock(user: false), "fixtures managed: loose allows and forces nothing")
    } else { check(false, "fixtures managed: loose.plist missing") }
    if let s = managedProfile(fixtures, "broken.plist") {
        let m = ManagedConfig.read(s)
        check(m.problems.count >= 5 && m.unknown == ["requireAppLok"] && m.requireAppLock == nil, "fixtures managed: broken names its problems and the typo \(m.problems)")
    } else { check(false, "fixtures managed: broken.plist missing") }
}

// The policy engine (Policy.swift) takes the MDM's new rules as its existing codes.
func runManagedPolicyEngineTests() {
    func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    var c = Policy.Context()
    c.managed = ManagedConfig.read(["allowedDeployTargets": ["preview"], "readOnlyProjects": ["*-prod"]])
    c.now = at("2027-01-05T09:00:00Z")
    check(Policy.decide(.deploy, project: "web", c).codes == ["mdm.deploy.off"], "policy engine: only previews from the phone")
    check(Policy.decide(.preview, project: "web", c).allowed, "policy engine: a preview passes")
    check(Policy.decide(.rollback, project: "api-prod", c).codes == ["mdm.project.blocked"] && Policy.decide(.cancel, project: "api-prod", c).allowed,
          "policy engine: a look-only project is not rolled back, a cancel still goes")
    c.managed = ManagedConfig.read(["workHours": "mon-fri 08:00-18:00", "timeZone": "Europe/Berlin", "freezeCalendar": ["2026-12-20/2027-01-02"]])
    check(Policy.decide(.deploy, project: "web", c).allowed, "policy engine: inside the MDM's work hours, outside its freeze")
    c.now = at("2027-01-05T18:30:00Z")
    check(Policy.decide(.deploy, project: "web", c).codes == ["hours.outside"], "policy engine: after the MDM's work hours")
    c.now = at("2026-12-29T10:00:00Z")
    check(Policy.decide(.deploy, project: "web", c).codes == ["freeze.active"] && Policy.decide(.preview, project: "web", c).allowed,
          "policy engine: the MDM's freeze calendar holds production, not previews")
    c.managed = ManagedConfig(); c.macFreezeUntil = at("2026-12-29T12:00:00Z")
    check(Policy.decide(.deploy, project: "web", c).codes == ["freeze.active"], "policy engine: the Mac's freeze from the snapshot")
    c.now = at("2026-12-29T12:00:00Z")
    check(Policy.decide(.deploy, project: "web", c).allowed, "policy engine: the Mac's freeze ends at its time")
    c.managed = ManagedConfig.read(["requireApprovals": 2]); c.rules = TeamRules.Rules(); c.approvals = .found([])
    check(Policy.decide(.deploy, project: "web", c).codes == ["approval.missing"], "policy engine: the MDM's approvals without any in the team file")
}
