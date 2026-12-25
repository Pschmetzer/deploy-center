// Checks of ios/App/NetGuard.swift, NetLog.swift, Retention.swift, Pseudonym.swift, DataInventory.swift, PrivacyMode.swift
// and ChangeRecord.swift (IDEEN-74 I/J/K). Called from main.swift; ios/Tests/privacy-rules.sh runs them alone (also on Linux).

import Foundation

func runCrashLogTests() {
    let json = Data(#"""
    {"crashDiagnostics":[{"diagnosticMetaData":{"appVersion":"2.0","signal":11,"exceptionReason":{"composedMessage":"secret-project"}},
      "callStackTree":{"callStacks":[{"threadAttributed":false,"callStackRootFrames":[{"binaryName":"Other","offsetIntoBinaryTextSegment":1}]},
        {"threadAttributed":true,"callStackRootFrames":[{"binaryName":"App","offsetIntoBinaryTextSegment":42,
          "subFrames":[{"binaryName":"UIKit","offsetIntoBinaryTextSegment":7}]}]}]}}],
     "hangDiagnostics":[{"diagnosticMetaData":{"hangDuration":"5 sec"}}]}
    """#.utf8)
    let blocks = CrashLog.blocks(fromDiagnostics: json)
    check(blocks == ["crash\nappVersion: 2.0\nsignal: 11\n  App +42\n  UIKit +7", "hang\nhangDuration: 5 sec"],
          "crash reports: the named fields and the stopped thread, no free text")
    check(CrashLog.blocks(fromDiagnostics: Data("not json".utf8)).isEmpty && CrashLog.blocks(fromDiagnostics: Data("{}".utf8)).isEmpty,
          "crash reports: anything else gives nothing")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crash-" + UUID().uuidString)
    let before = CrashLog.url
    CrashLog.url = folder.appendingPathComponent("reports")
    defer { CrashLog.url = before; try? FileManager.default.removeItem(at: folder) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    CrashLog.add(["old"], at: now.addingTimeInterval(-31 * 86_400), now: now)
    for i in 0..<12 { CrashLog.add(["r\(i)"], at: now.addingTimeInterval(Double(i - 20)), now: now) }
    let kept = CrashLog.load(now: now)
    check(kept.count == CrashLog.limit && kept.first?.lines == ["r11"] && !kept.contains { $0.lines == ["old"] },
          "crash reports: the newest ten, nothing older than 30 days")
    check(CrashLog.text(Array(kept.prefix(1))).hasSuffix("r11"), "crash reports: the text to share")
    CrashLog.clear()
    check(CrashLog.load(now: now).isEmpty, "crash reports: cleared")
}

func runPrivacyNetTests() {
    runCrashLogTests()
    // Backoff: Retry-After wins, else 1, 2, 4 s with at most a quarter more, never past the longest wait (I675–I678).
    check(NetGuard.backoff(attempt: 1, retryAfter: nil, longest: 8, jitter: 0) == 1, "backoff: first wait 1 s")
    check(NetGuard.backoff(attempt: 3, retryAfter: nil, longest: 8, jitter: 1) == 5, "backoff: third wait 4 s + 25 %")
    check(NetGuard.backoff(attempt: 9, retryAfter: nil, longest: 8, jitter: 0.5) == 8, "backoff: capped at the longest wait")
    check(NetGuard.backoff(attempt: 1, retryAfter: 3, longest: 8, jitter: 1) == 3, "backoff: Retry-After as given")
    check(NetGuard.backoff(attempt: 1, retryAfter: 0, longest: 8, jitter: 0) == 1, "backoff: Retry-After 0 waits 1 s")
    check(NetGuard.backoff(attempt: 1, retryAfter: 60, longest: 8, jitter: 0) == nil, "backoff: a long Retry-After is not slept through")
    check(NetGuard.mayRetry(method: "get") && !NetGuard.mayRetry(method: "POST") && !NetGuard.mayRetry(method: "DELETE") && !NetGuard.mayRetry(method: "PATCH"),
          "retry: reads only, never a POST (I677)")

    // Size (I704–I706).
    check(!NetGuard.tooLarge(bytes: 1_000_000), "size: 1 MB is read")
    check(NetGuard.tooLarge(bytes: NetGuard.maxBytes + 1), "size: over 8 MB is refused")
    check(NetGuard.tooLarge(bytes: 10, expected: 20_000_000), "size: a Content-Length over the limit is refused before reading")

    // Redirects (I707–I709).
    let api = URL(string: "https://api.vercel.com/v6/deployments")
    check(NetGuard.followRedirect(from: api, to: URL(string: "https://api.vercel.com/v7/deployments")), "redirect: same host is followed")
    check(!NetGuard.followRedirect(from: api, to: URL(string: "https://evil.example/x")), "redirect: another host is not followed")
    check(!NetGuard.followRedirect(from: api, to: URL(string: "http://api.vercel.com/x")), "redirect: not to plain http")
    check(!NetGuard.followRedirect(from: api, to: nil), "redirect: no target, no redirect")
    let h = NetGuard.redirectHeaders(["Authorization": "Bearer x", "Accept": "application/json"], from: api, to: URL(string: "https://other.example/"))
    check(h["Authorization"] == nil && h["Accept"] == "application/json", "redirect: Authorization dropped for another host")
    check(NetGuard.redirectHeaders(["Authorization": "Bearer x"], from: api, to: api)["Authorization"] == "Bearer x", "redirect: kept on the same host")

    // A Wi-Fi login page (I735–I736).
    let html = Data("<!DOCTYPE html><html><body>Hotel Wi-Fi login</body></html>".utf8)
    check(NetGuard.captivePortal(status: 200, contentType: "text/html; charset=utf-8", body: html), "captive: HTML with 200 is a login page")
    check(NetGuard.captivePortal(status: 200, contentType: nil, body: Data("  <html>".utf8)), "captive: HTML without a type")
    check(!NetGuard.captivePortal(status: 200, contentType: "application/json", body: Data("{}".utf8)), "captive: JSON is no login page")
    check(!NetGuard.captivePortal(status: 502, contentType: "text/html", body: html), "captive: a 502 page is an error, not a login")
    check(!NetGuard.captivePortal(status: 200, contentType: "text/html", body: Data()), "captive: an empty answer is none")

    // Error kinds and the TLS hint (I673, I732–I733).
    check(NetGuard.kind(urlErrorCode: -1009) == .offline && NetGuard.kind(urlErrorCode: -1003) == .dns && NetGuard.kind(urlErrorCode: -1202) == .tls
          && NetGuard.kind(urlErrorCode: -1001) == .timeout && NetGuard.kind(urlErrorCode: -1004) == .refused && NetGuard.kind(urlErrorCode: -999) == .other,
          "kinds: offline, DNS, TLS, timeout, refused, other")
    check(NetGuard.kind(httpStatus: 503) == .http, "kinds: an HTTP status")
    check(NetGuard.tlsHint(urlErrorCode: -1202)?.contains("api.github.com") == true, "TLS: an untrusted certificate names TLS inspection and the hosts")
    check(NetGuard.tlsHint(urlErrorCode: -1001) == nil, "TLS: no hint for a timeout")
    check(NetGuard.timeout(managed: 300, own: 30) == 120 && NetGuard.timeout(managed: 5, own: 30) == 10 && NetGuard.timeout(managed: nil, own: 30) == 30,
          "MDM timeout: 10–120 s, else the app's (I674)")
    check(NetGuard.refreshInterval(own: 60, managedMinimumMinutes: 5) == 300 && NetGuard.refreshInterval(own: 900, managedMinimumMinutes: 5) == 900,
          "MDM: the refresh is never shorter than the company's minimum (I701)")

    // The network log (I665–I669, I739).
    check(NetLog.normalize("/v6/deployments/dpl_8sjAbc12?teamId=team_x") == "/v6/deployments/:id", "netlog: an id and the query go")
    check(NetLog.normalize("/v1/services/srv-abc123/deploys") == "/v1/services/:id/deploys", "netlog: a Render id")
    check(NetLog.normalize("/repos/acme/shop/commits/0123456789abcdef0123") == "/repos/:name/:name/commits/:id", "netlog: owner, repo and sha")
    check(NetLog.normalize("/v9/projects/7f0e8a2c-11b3-4c2d-9e2a-0d1f2a3b4c5d/env") == "/v9/projects/:id/env", "netlog: a UUID")
    check(NetLog.normalize("/user") == "/user" && NetLog.normalize("/v2/user") == "/v2/user", "netlog: plain words stay")
    let log = NetLog()
    let t = Date(timeIntervalSince1970: 1_798_000_000)
    log.beginRefresh()
    log.note(method: "get", url: URL(string: "https://api.vercel.com/v9/projects?limit=100"), status: 200, ms: 120, bytes: 2048, at: t)
    log.note(method: "GET", url: URL(string: "https://api.github.com/repos/acme/shop/commits/main"), status: 304, ms: 80, bytes: 0, at: t)
    log.beginRefresh()
    log.note(method: "GET", url: URL(string: "https://api.render.com/v1/services"), status: 0, ms: 30000, bytes: 0, kind: "timeout", at: t)
    check(log.calls.count == 3 && log.calls[0].method == "GET", "netlog: three calls, method upper case")
    check(NetLog.callsPerRefresh(log.calls) == [1, 2], "netlog: calls per refresh, newest first")
    check(NetLog.bytesPerHostAndDay(log.calls).first(where: { $0.host == "api.vercel.com" })?.bytes == 2048, "netlog: bytes per host and day")
    check(NetLog.failuresByKind(log.calls).map(\.kind) == ["timeout"], "netlog: failures by kind")
    let rep = NetLog.report(log.calls).joined(separator: "\n")
    check(rep.contains("3 calls") && rep.contains("/repos/:name/:name/commits/main") && !rep.contains("acme") && !rep.contains("limit=100") && rep.contains("api.vercel.com 2 KB"),
          "netlog: the report has no names and no query")
    for i in 0..<250 { log.note(method: "GET", url: URL(string: "https://api.github.com/user"), status: 200, ms: i, bytes: 1) }
    check(log.calls.count == NetLog.capacity, "netlog: at most 200 calls")
    log.removeAll(); check(log.calls.isEmpty, "netlog: emptied")

    // Diagnosis lines.
    var f = Diagnostics.Facts(version: "1", build: "1", system: "iOS", language: "en", projects: 0, failed: 0, waiting: 0, histories: 0, pins: 0, hidden: 0,
                              listAt: nil, offline: false, demo: false, vercelKey: false, renderKey: false, githubKey: false, errors: [], cacheBytes: 0)
    f.network = ["Network: 2 calls, 1 KB"]; f.privacy = PrivacyMode(maskNames: true).diagnosisLine
    let d = Diagnostics.report(f)
    check(d.contains("Network: 2 calls") && d.contains("Privacy: hidden names"), "diagnosis: network and privacy lines (I668, J796)")

    // Retention (J724–J726, J761, J789).
    check(Retention.days(.history) == 30 && Retention.days(.history, chosen: 7) == 7 && Retention.days(.history, chosen: 12) == 30,
          "retention: 30 days, or a choice of 7/30/90")
    check(Retention.days(.history, chosen: 90, managed: 14) == 14, "retention: the company's period wins")
    check(Retention.days(.audit) == nil && Retention.days(.audit, managed: 365) == 365, "retention: the audit log is kept unless a policy says")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let dates = [now.addingTimeInterval(-40 * 86_400), now.addingTimeInterval(-2 * 86_400), now]
    let k = Retention.keep(dates, date: { $0 }, days: 30, now: now)
    check(k.kept.count == 2 && k.removed == 1, "retention: what is older goes")
    check(Retention.keep(dates, date: { $0 }, days: nil, now: now).removed == 0, "retention: no period, nothing goes")
    let r = Retention.Report(removed: [.notes: 1, .history: 3, .failedLogs: 0])
    check(r.detail == "history 3, notes 1" && r.entry(at: now)?.event == .dataDeleted, "retention: the deletion as an audit entry")
    check(Retention.Report().entry(at: now) == nil, "retention: nothing deleted, no entry")

    // Pseudonyms (J744–J748).
    check(Pseudonym.initials("Ada Lovelace") == "AL" && Pseudonym.initials("dev-one") == "DO" && Pseudonym.initials("ölaf") == "Ö"
          && Pseudonym.initials("李小龍") == "李" && Pseudonym.initials("  ") == "?" && Pseudonym.initials("Émile Zola Extra") == "ÉZ",
          "pseudonym: initials, Unicode-safe")
    var m1 = Pseudonym.Map(salt: "a"), m2 = Pseudonym.Map(salt: "b")
    check(m1.name("dev-one") == "Person 1" && m1.name("dev-two") == "Person 2" && m1.name("DEV-ONE") == "Person 1", "pseudonym: same person, same stand-in")
    check(m1.name("") == "" && m1.count == 2, "pseudonym: empty stays empty")
    check(m1.tag("dev-one") != m2.tag("dev-one") && m1.tag("dev-one") == m1.tag("Dev-One"), "pseudonym: another export, another salt (J748)")
    var m3 = Pseudonym.Map(salt: "c")
    let rows = Pseudonym.rows([["by": "dev-one", "project": "shop"], ["by": "dev-two", "project": "shop"], ["by": "dev-one", "project": "blog"]],
                              columns: ["by"], map: &m3)
    check(rows.map { $0["by"] ?? "" } == ["Person 1", "Person 2", "Person 1"] && rows[2]["project"] == "blog", "pseudonym: export rows")

    // The inventory (J749).
    check(Set(DataInventory.kinds.map(\.id)).count == DataInventory.kinds.count, "inventory: ids are unique")
    let inv = DataInventory.report(counts: ["history": 12], german: false)
    check(inv.contains("Deploy history per project (no log text) — 12 (can name people)") && inv.contains("requests go only to"), "inventory: the answer text")
    check(DataInventory.report(counts: [:], german: true).hasPrefix("Daten dieser App"), "inventory: in German")

    // Private mode and k-anonymity (J770–J771, J791–J792).
    let mine = PrivacyMode(maskNames: false, hideAuthors: true)
    let merged = mine.merged(managed: PrivacyMode(maskNames: true))
    check(merged.maskNames && merged.hideAuthors && !merged.hideCommitTexts, "privacy: the company turns on, never off")
    check(mine.effective(privateMode: true) == .presentation, "privacy: private mode hides everything")
    check(mine.author("Ada Lovelace") == "AL" && PrivacyMode().author("Ada") == "Ada", "privacy: authors as initials")
    check(PrivacyMode(hideCommitTexts: true).commitText("fix") == nil && PrivacyMode().commitText("fix") == "fix", "privacy: commit texts hidden")
    check(PrivacyMode().diagnosisLine == "Privacy: no switch on", "privacy: diagnosis with nothing on")
    let ud = UserDefaults(suiteName: "privacy-net-tests")!
    ud.set(true, forKey: PrivacyMode.hideAuthorsKey)
    check(PrivacyMode.shownAuthor("Ada Lovelace", defaults: ud) == "AL", "privacy: the setting shows initials")
    ud.removePersistentDomain(forName: "privacy-net-tests")
    check(KAnon.perPerson(["a": 1, "b": 2, "c": 3, "d": 1]) == nil, "k-anon: four people show only the total")
    check(KAnon.perPerson(["a": 1, "b": 2, "c": 3, "d": 1, "e": 1])?.count == 5 && KAnon.total(["a": 1, "b": 2]) == 3, "k-anon: five people show per person")

    // Proxy, background on a costly network, the deletion report, a diagnosis without logins (I670, I672, I737, J750, J755).
    check(NetGuard.proxyOn(["HTTPEnable": NSNumber(value: 1)]) && NetGuard.proxyOn(["ProxyAutoConfigEnable": 1]) && !NetGuard.proxyOn(["HTTPEnable": 0])
          && !NetGuard.proxyOn(nil), "proxy: manual or PAC, else none")
    check(NetGuard.backgroundAllowed(expensive: true, constrained: false, wifiOnly: false) && !NetGuard.backgroundAllowed(expensive: true, constrained: false, wifiOnly: true)
          && !NetGuard.backgroundAllowed(expensive: false, constrained: true, wifiOnly: false), "background: not in Low Data Mode, Wi-Fi only when asked")
    check(DataInventory.deletedText(counts: ["keys": 2, "history": 0, "inbox": 5], german: false) == "Removed: 2 keys, 5 notifications. Settings stay.", "deletion report")
    check(DataInventory.deletedText(counts: [:], german: true).hasPrefix("Entfernt."), "deletion report: nothing stored")
    check(DataInventory.shortInfo.contains("Vercel") && !DataInventory.shortInfo.contains("Deploy Center server"), "short info: one central text")
    var g = f; g.errors = ["GitHub: dev-one has no access to acme/shop"]; g.proxy = true
    let gd = Diagnostics.report(g)
    check(!gd.contains("dev-one") && !gd.contains("acme") && gd.contains("GitHub 1") && gd.contains("Proxy on the device: yes"), "diagnosis: no login, no repo, only counts")

    // Change records (K855, K857, K862, K864, K869, K871).
    check(Ticket.find(in: "UTF-8 fix for OPS-77 and ABC-1") == "OPS-77" && Ticket.find(in: "closes #42") == "#42" && Ticket.find(in: "ISO-8601 dates") == nil,
          "ticket: the first one, not UTF-8 or ISO-8601")
    check(Ticket.of(typed: " ", commit: "OPS-9 checkout") == "OPS-9" && Ticket.of(typed: "SEC-1", commit: "OPS-9") == "SEC-1", "ticket: typed wins over the commit")
    let entry = AuditLog.Entry(at: now, event: .deployStarted, platform: "Vercel", name: "shop", detail: "", ticket: "fix for OPS-12")
    check(AuditLog.line(entry, prevLine: nil)?.contains("\"ticket\":\"OPS-12\"") == true, "audit: the ticket is in the line")
    check(AuditLog.line(AuditLog.Entry(at: now, event: .note, platform: "iPhone", name: "", detail: "x", ticket: "none here"), prevLine: nil)?.contains("ticket") == false,
          "audit: no ticket, no field")
    check(OwnCommits.share(authors: ["dev-one", "Dev-One", "dev-two", "bot"], me: "dev-one") == (2, 4), "own commits: 2 of 4")
    check(OwnCommits.hint(authors: ["dev-one", "dev-two"], me: "dev-one", approvedByOther: false)?.contains("1 of the 2") == true, "own commits: the hint")
    check(OwnCommits.note(authors: ["dev-one", "dev-two", ""], me: "dev-one") == "You wrote 1 of the 3 commits." && OwnCommits.note(authors: ["dev-two"], me: "dev-one") == nil
          && OwnCommits.note(authors: [""], me: "") == nil, "own commits: the deploy question's line")
    check(OwnCommits.hint(authors: ["dev-one"], me: "dev-one", approvedByOther: true) == nil && OwnCommits.hint(authors: ["dev-two"], me: "dev-one", approvedByOther: false) == nil,
          "own commits: no hint with a second approval or none of one's own")
    let fg = Followup.Forced(id: Followup.id(at: now.addingTimeInterval(-30 * 3600), project: "shop"), at: now.addingTimeInterval(-30 * 3600), project: "shop")
    let fresh = Followup.Forced(id: "x-blog", at: now.addingTimeInterval(-3600), project: "blog")
    check(fg.id == "1799892000-shop", "follow-up: the id as deploys change shows it")
    check(Followup.due([fg, fresh], notedIDs: [], now: now) == [fg] && Followup.due([fg], notedIDs: [fg.id], now: now).isEmpty, "follow-up: due after 24 h, until noted")
    check(Followup.reminder([fg])?.contains("shop") == true && Followup.reminder([]) == nil, "follow-up: the reminder")
    check(Followup.entry(fg, note: "checked the payment logs", by: "dev-two", platform: "Vercel", at: now)?.event == .followup
          && Followup.entry(fg, note: "  ", by: "", platform: "Vercel", at: now) == nil, "follow-up: the audit entry, not for an empty note")
    check(Cooldown.minutesLeft(newestCommit: now.addingTimeInterval(-10 * 60), cooldown: 30, now: now) == 20, "cooldown: 20 min left")
    check(Cooldown.minutesLeft(newestCommit: now.addingTimeInterval(-40 * 60), cooldown: 30, now: now) == nil
          && Cooldown.minutesLeft(newestCommit: now, cooldown: nil, now: now) == nil, "cooldown: none after the wait or without the rule")
}
