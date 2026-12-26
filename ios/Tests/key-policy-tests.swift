// Checks of the keys in a company (IDEEN-74 G): ios/App/KeyPolicy.swift, GitHubSSO.swift, DeviceFlow.swift,
// KeyCalendar.swift and the key settings of ManagedConfig.swift. Made-up values only, never a real key. Called from
// main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runKeyPolicyTests() {
    let now = Date(timeIntervalSince1970: 1_798_000_000)   // 2026-12-23 04:26 UTC
    let day: TimeInterval = 86_400

    // The switch "Strict protection": every key that is there is written again, also after one was refused.
    var written: [String] = []
    let kept = ["a": "1", "c": "3", "d": "4"]
    let all = KeyPolicy.rewrite(["a", "b", "c", "d"], read: { kept[$0] }, write: { k, v in written.append(k + v); return k != "c" })
    check(written == ["a1", "c3", "d4"] && !all, "keys: rewrite tries every key there is and says when one was refused")
    check(KeyPolicy.rewrite(["a", "b"], read: { kept[$0] }, write: { _, _ in true }) && KeyPolicy.rewrite(["b"], read: { kept[$0] }, write: { _, _ in false }),
          "keys: nothing to write is no failure")

    // Kind from the prefix (501, 502, 525)
    check(KeyPolicy.kind(of: "ghp_" + String(repeating: "a", count: 36)) == .githubClassic, "keys: ghp_ is a classic GitHub token")
    check(KeyPolicy.kind(of: " github_pat_11AAAA_bbbb ") == .githubFineGrained, "keys: github_pat_ is fine-grained (spaces around ignored)")
    check(KeyPolicy.kind(of: "gho_abc") == .githubOAuth && KeyPolicy.kind(of: "ghu_abc") == .githubApp, "keys: gho_ OAuth, ghu_ app")
    check(KeyPolicy.kind(of: "rnd_abcdef") == .render, "keys: rnd_ is Render")
    check(KeyPolicy.kind(of: "AbCdEfGhIjKlMnOpQrStUvWx") == .vercel && KeyPolicy.kind(of: "vcp_x") == .vercel, "keys: 24 letters or vcp_ is Vercel")
    check(KeyPolicy.kind(of: "AbCdEfGhIjKlMnOpQrStUvW") == .unknown && KeyPolicy.kind(of: "") == .unknown, "keys: anything else is unknown")
    check(KeyPolicy.Kind.allCases.allSatisfy { !$0.label.isEmpty }, "keys: every kind has a label")

    // Wrong field (524)
    check(KeyPolicy.wrongField("ghp_abc", field: "vercel")?.contains("GitHub field") == true, "keys: a GitHub token in the Vercel field")
    check(KeyPolicy.wrongField("rnd_abc", field: "github")?.contains("Render field") == true, "keys: a Render key in the GitHub field")
    check(KeyPolicy.wrongField("ghp_abc", field: "GitHub") == nil && KeyPolicy.wrongField("x", field: "vercel") == nil, "keys: right field or unknown: no hint")

    // Policy: fine-grained only (501), least privilege (505)
    check(KeyPolicy.kindProblem(.githubClassic, fineGrainedOnly: true) != nil, "keys: classic refused under fine-grained only")
    check(KeyPolicy.kindProblem(.githubFineGrained, fineGrainedOnly: true) == nil && KeyPolicy.kindProblem(.githubClassic, fineGrainedOnly: false) == nil
          && KeyPolicy.kindProblem(.render, fineGrainedOnly: true) == nil, "keys: fine-grained, no policy or another host pass")
    check(KeyPolicy.scopeHint(["repo", "read:org"]) != nil && KeyPolicy.scopeHint(["read:org"]) == nil, "keys: the repo scope gets the least-privilege hint")

    // Expiry (503, 507, 508, 568)
    check(KeyPolicy.stage(now.addingTimeInterval(-1), now: now) == .expired, "keys: past is expired")
    check(KeyPolicy.stage(now.addingTimeInterval(3 * day), now: now) == .week, "keys: 3 days is under a week")
    check(KeyPolicy.stage(now.addingTimeInterval(20 * day), now: now) == .month, "keys: 20 days is under a month")
    check(KeyPolicy.stage(now.addingTimeInterval(40 * day), now: now) == .ok && KeyPolicy.stage(nil, now: now) == .ok, "keys: 40 days or no end is fine")
    check(KeyPolicy.Stage.expired < .week && KeyPolicy.Stage.month < .ok, "keys: stages are ordered")
    check(KeyPolicy.warnStep(now.addingTimeInterval(20 * day), now: now) == nil, "keys: no warning 20 days before")
    check(KeyPolicy.warnStep(now.addingTimeInterval(14 * day + 60), now: now) == 14, "keys: warn 14 days before")
    check(KeyPolicy.warnStep(now.addingTimeInterval(7 * day + 60), now: now) == 7, "keys: warn 7 days before")
    check(KeyPolicy.warnStep(now.addingTimeInterval(3600), now: now) == 1, "keys: warn on the last day")
    check(KeyPolicy.warnStep(now, now: now) == 0, "keys: 0 once ended")
    check(KeyPolicy.shouldNotify(step: 14, lastNotified: nil) && !KeyPolicy.shouldNotify(step: 14, lastNotified: 14)
          && KeyPolicy.shouldNotify(step: 7, lastNotified: 14) && !KeyPolicy.shouldNotify(step: nil, lastNotified: nil)
          && !KeyPolicy.shouldNotify(step: 0, lastNotified: 0), "keys: notify once per step, expired only once")
    check(KeyPolicy.vercelExpiry(1_798_000_000_000) == now && KeyPolicy.vercelExpiry(nil) == nil && KeyPolicy.vercelExpiry(0) == nil, "keys: Vercel expiresAt in ms")
    check(KeyPolicy.vercelScope([["type": "user"], ["type": "team", "teamId": "team_x"]]) == "team" && KeyPolicy.vercelScope([]) == "personal",
          "keys: Vercel token scope team or personal")

    // Age (509)
    check(KeyPolicy.maxAge(policy: nil) == 90 && KeyPolicy.maxAge(policy: 30) == 30, "keys: 90 days unless the MDM says")
    check(KeyPolicy.tooOld(ageDays: 31, policy: 30) && !KeyPolicy.tooOld(ageDays: 31, policy: nil) && !KeyPolicy.tooOld(ageDays: nil, policy: 1),
          "keys: older than the policy")

    // Rotation (510–513)
    var r = KeyPolicy.Rotation(provider: "vercel", started: now, oldFingerprint: "aaaaaaaaaaaa")
    check(!r.pasted(fingerprint: "bbbbbbbbbbbb", testPassed: true) && r.step == .create, "rotation: no paste before the new key exists")
    r.created()
    check(!r.pasted(fingerprint: "bbbbbbbbbbbb", testPassed: false) && r.step == .paste, "rotation: a key that failed the test does not replace")
    check(!r.pasted(fingerprint: "aaaaaaaaaaaa", testPassed: true), "rotation: the old key again is no rotation")
    check(r.pasted(fingerprint: "bbbbbbbbbbbb", testPassed: true) && r.step == .revoke && r.auditDetail == nil, "rotation: a tested key moves on")
    let saved = KeyPolicy.Rotation.decoded(r.encoded())
    check(saved == r, "rotation: saved and read back")
    r.revoked()
    check(r.finished && r.auditDetail == "replaced aaaaaaaaaaaa with bbbbbbbbbbbb", "rotation: done, the audit line names both fingerprints")
    var c = KeyPolicy.Rotation(provider: "render", started: now)
    c.created(); c.cancel(); c.revoked()
    check(c.cancelled && c.step == .paste, "rotation: a cancelled rotation stays where it was")
    check(KeyPolicy.mayReplace(testStatus: 200) && !KeyPolicy.mayReplace(testStatus: 401) && !KeyPolicy.mayReplace(testStatus: nil), "keys: replace only after whoami 200")

    // Fingerprints (514)
    let fp = KeyPolicy.fingerprint("made-up-key-1")
    check(fp.count == 12 && fp == KeyPolicy.fingerprint(" made-up-key-1\n") && fp != KeyPolicy.fingerprint("made-up-key-2")
          && !fp.contains("made"), "keys: a 12-character fingerprint, same for the same key")
    // A key reported as leaked: the same value for the same host is out, everything else stays.
    let marks = [KeyPolicy.leakedMark("vercel", "made-up-key-1")]
    check(KeyPolicy.isLeaked("vercel", "made-up-key-1\n", marks: marks) && !KeyPolicy.isLeaked("vercel", "made-up-key-2", marks: marks)
          && !KeyPolicy.isLeaked("render", "made-up-key-1", marks: marks) && !marks[0].contains("made"), "keys: a leaked key is marked by host and fingerprint")
    check(KeyPolicy.sharedWithMac(phone: ["Vercel": fp, "Render": "x"], mac: ["Vercel": fp, "Render": "y"]) == ["Vercel"], "keys: the same key on Mac and phone")

    // Name suggestion (515, 516)
    check(KeyPolicy.suggestedName(model: "iPhone16,2", now: now) == "deploy-center-iphone-2026-12", "keys: name from the model type and month")
    check(KeyPolicy.suggestedName(model: "iPad13,1", now: now).hasPrefix("deploy-center-ipad-")
          && KeyPolicy.suggestedName(model: "Alex's phone", now: now) == "deploy-center-iphone-2026-12", "keys: never a device name")

    // Scopes (517)
    check(KeyPolicy.scopesText(provider: "github").contains("- Contents: read") && !KeyPolicy.scopesText(provider: "github").contains("write"),
          "keys: GitHub scopes are read-only")
    check(KeyPolicy.recommendedScopes.map(\.provider) == ["github", "vercel", "render"], "keys: scopes for the three hosts")

    // Attempts (544)
    var a = KeyPolicy.Attempts()
    a.failed(now: now); a.failed(now: now)
    check(!a.locked(now: now), "keys: two wrong keys do not lock")
    a.failed(now: now)
    check(a.locked(now: now) && a.secondsLeft(now: now) == 60 && !a.locked(now: now.addingTimeInterval(61)), "keys: the third locks for a minute")
    a.passed()
    check(!a.locked(now: now) && a.failures == 0, "keys: a good key clears it")

    // 401 (569, 570), diagnosis (564)
    check(KeyPolicy.refusal(status: 401, lastSuccess: nil) == .firstTest && KeyPolicy.refusal(status: 401, lastSuccess: now) == .afterSuccess
          && KeyPolicy.refusal(status: 200, lastSuccess: nil) == KeyPolicy.Refusal.none, "keys: 401 at first vs after success")
    check(KeyPolicy.refusalText(.afterSuccess, host: "Render")?.contains("revoked") == true && KeyPolicy.refusalText(.none, host: "x") == nil, "keys: revoked text")
    check(KeyPolicy.diagnosis(status: 200, milliseconds: 4200).contains("slow") && KeyPolicy.diagnosis(status: 401, milliseconds: 80).contains("refused")
          && KeyPolicy.diagnosis(status: nil, milliseconds: nil).contains("network") && KeyPolicy.diagnosis(status: 200, milliseconds: 120) == "Works (120 ms)."
          && KeyPolicy.diagnosis(status: 500, milliseconds: 4200) == "The host answered 500.",
          "keys: network vs key")

    // Strict protection (576)
    check(KeyPolicy.needsRewrite(strict: true, writtenStrict: nil) && !KeyPolicy.needsRewrite(strict: true, writtenStrict: true)
          && !KeyPolicy.needsRewrite(strict: false, writtenStrict: false), "keys: write again after strict protection was turned on")

    // Use per hour (566)
    let h0 = Date(timeIntervalSince1970: 1_798_002_000)   // a full hour
    let use = KeyPolicy.usePerHour([KeyPolicy.Sample(at: h0.addingTimeInterval(60), remaining: 4900, limit: 5000),
                                    KeyPolicy.Sample(at: h0.addingTimeInterval(1800), remaining: 4700, limit: 5000),
                                    KeyPolicy.Sample(at: h0.addingTimeInterval(3700), remaining: 4990, limit: 5000)])
    check(use.count == 2 && use[0].hour == h0 && use[0].used == 300 && use[1].used == 10, "keys: calls used per hour")

    // Inventory (528)
    let inv = KeyPolicy.inventory([
        KeyPolicy.Entry(host: "Vercel", kind: .vercel, ageDays: 10, expires: now.addingTimeInterval(30 * day), fingerprint: fp, origin: "typed"),
        KeyPolicy.Entry(host: "GitHub", kind: .githubFineGrained, ageDays: nil, expires: nil, fingerprint: nil, origin: "mac"),
    ], now: now)
    check(inv.contains("GitHub: GitHub fine-grained token, age not known, from the Mac link") && inv.contains("fingerprint \(fp)")
          && inv.contains("ends 2027-01-22") && inv.split(separator: "\n").count == 3, "keys: the inventory names kind, age, end, origin, fingerprint")
    check(!inv.contains("made-up-key"), "keys: the inventory holds no value")

    // GitHub SSO header (550–553)
    check(GitHubSSO.parse("required; url=https://github.com/orgs/acme/sso?authorization_request=AB12")
          == .required(URL(string: "https://github.com/orgs/acme/sso?authorization_request=AB12")), "sso: required with the authorize page")
    check(GitHubSSO.parse("required; url=https://github.com.evil.example/orgs/acme/sso") == .required(nil), "sso: a foreign host is dropped")
    check(GitHubSSO.parse("required; url=http://github.com/x") == .required(nil)
          && GitHubSSO.parse("required; url=https://user@github.com/x") == .required(nil), "sso: no http, no user in the link")
    check(GitHubSSO.parse("partial-results; organizations=21955855,20582480") == .partial(orgIds: ["21955855", "20582480"]), "sso: partial results")
    check(GitHubSSO.parse(nil) == nil && GitHubSSO.parse("something") == nil, "sso: no or another header")
    check(GitHubSSO.partial(orgIds: ["1", "2"]).text.hasPrefix("2 organizations are hidden"), "sso: the footer text counts")

    // Device flow (539, 540)
    var flow = DeviceFlow()
    flow.started(["device_code": "dc-1", "user_code": "WDJB-MJHT", "verification_uri": "https://github.com/login/device",
                  "interval": 5, "expires_in": 900], now: now)
    check(flow.nextPoll == 5 && flow.deviceCode == "dc-1", "device flow: waiting, poll every 5 s")
    check(flow.polled(["error": "authorization_pending"], now: now) == nil && flow.nextPoll == 5, "device flow: pending keeps waiting")
    _ = flow.polled(["error": "slow_down"], now: now)
    check(flow.nextPoll == 10, "device flow: slow_down adds 5 s")
    check(flow.polled(["access_token": "made-up-token"], now: now) == "made-up-token" && flow.state == .done && flow.deviceCode == nil,
          "device flow: the token once, then done and nothing kept")
    var late = DeviceFlow()
    late.started(["device_code": "d", "user_code": "u", "verification_uri": "https://github.com/login/device", "expires_in": 60], now: now)
    _ = late.polled(["error": "authorization_pending"], now: now.addingTimeInterval(61))
    check(late.state == .failed(DeviceFlow.expiredText), "device flow: past expires_in it fails")
    var denied = DeviceFlow()
    denied.started(["device_code": "d", "user_code": "u", "verification_uri": "https://github.com/login/device"], now: now)
    _ = denied.polled(["error": "access_denied"], now: now)
    if case .failed = denied.state { check(true, "device flow: denied fails") } else { check(false, "device flow: denied fails") }
    var broken = DeviceFlow()
    broken.started(["device_code": "d", "user_code": "u", "verification_uri": "https://github.com/login/device"], now: now)
    broken.fail("timeout")
    check(broken.state == .failed("timeout") && broken.deviceCode == nil && broken.nextPoll == nil, "device flow: a failed request keeps its reason")
    var forged = DeviceFlow()
    forged.started(["device_code": "d", "user_code": "u", "verification_uri": "https://evil.example/login/device"], now: now)
    if case .failed = forged.state { check(forged.deviceCode == nil, "device flow: a foreign verification page is refused") } else { check(false, "device flow: a foreign verification page is refused") }
    check(DeviceFlow.validClientId("Iv1.0123456789abcdef") && !DeviceFlow.validClientId("a b") && !DeviceFlow.validClientId(""), "device flow: client ids")

    // Calendar (546, 547)
    let ics = KeyCalendar.ics([KeyCalendar.Item(host: "GitHub", kind: "fine-grained", ends: now.addingTimeInterval(10 * day)),
                               KeyCalendar.Item(host: "Vercel", kind: "team, 90 days; note", ends: now.addingTimeInterval(2 * day))], now: now)
    check(ics.hasPrefix("BEGIN:VCALENDAR\r\n") && ics.hasSuffix("END:VCALENDAR\r\n"), "calendar: a VCALENDAR with CRLF")
    check(ics.components(separatedBy: "BEGIN:VEVENT").count == 3 && ics.contains("DTSTART;VALUE=DATE:20261225") && ics.contains("TRIGGER:-P7D"),
          "calendar: one all-day event per key, an alarm a week before")
    check(ics.range(of: "Vercel")!.lowerBound < ics.range(of: "GitHub key")!.lowerBound, "calendar: the soonest first")
    check(ics.contains("team\\, 90 days\\; note"), "calendar: commas and semicolons escaped")
    check(KeyCalendar.escape("a\\b\nc") == "a\\\\b\\nc", "calendar: backslash and new line escaped")
    let long = KeyCalendar.fold("SUMMARY:" + String(repeating: "ä", count: 60))
    check(long.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 } && long.contains("\r\n "), "calendar: folded at 75 octets")
    check(long.replacingOccurrences(of: "\r\n ", with: "") == "SUMMARY:" + String(repeating: "ä", count: 60), "calendar: unfolding gives the line back")

    // MDM (535, 540, 571, 574, 575)
    let m = ManagedConfig.read(["githubFineGrainedOnly": true, "allowLinkedKeys": false, "githubOAuthClientId": "Iv1.abc123", "allowKeyEdit": false])
    check(m.problems.isEmpty && m.githubFineGrainedOnly == true && m.githubOAuthClientId == "Iv1.abc123", "managed keys: read")
    check(m.refusal(.saveKey) != nil && m.refusal(.deleteKey) == nil, "managed keys: no saving, deleting stays (an emergency)")
    check(m.refusal(.linkedKeys) != nil && ManagedConfig.read(nil).refusal(.linkedKeys) == nil, "managed keys: borrowed keys off")
    check(m.macKeysRefusal != nil && ManagedConfig.read(["allowMacLink": false]).macKeysRefusal != nil
          && ManagedConfig.read(nil).macKeysRefusal == nil, "managed keys: no keys from the Mac with either rule")
    check(m.keyEditRefusal([("ghp_old", "ghp_new")]) != nil
          && m.keyEditRefusal([(nil, "ghp_new"), ("ghp_old", ""), ("ghp_old", "ghp_old")]) == nil
          && ManagedConfig.read(nil).keyEditRefusal([("ghp_old", "ghp_new")]) == nil,
          "managed keys: a set key is not replaced; set-up and deleting stay")
    check(ManagedConfig.read(["githubOAuthClientId": "bad id!"]).problems == ["githubOAuthClientId: letters, digits and dots only"], "managed keys: a bad client id is named")
    let fb = ManagedConfig.feedback(config: m, appVersion: "1.0", keysSet: [], oldestKeyDays: nil, now: now, soonestKeyEnd: now.addingTimeInterval(5 * day + 10))
    check(fb["keyEndsInDays"] as? Int == 5, "managed keys: the soonest end goes to the MDM in days")
    check(ManagedConfig.feedback(config: m, appVersion: "1.0", keysSet: [], oldestKeyDays: nil, now: now)["keyEndsInDays"] == nil, "managed keys: no end, no field")

    // Audit (512, 531, 577): the new events are notes in the Mac journal
    for e in [AuditLog.Event.keyReplaced, .keysRewritten, .keySuspected, .accessReviewed, .identityChanged, .accessLost] {
        check(e.result == "note", "audit: \(e.rawValue) is a note")
    }
    // Never a key in the audit log (521): a made-up key in a detail is masked before it is stored.
    let leak = AuditLog.line(AuditLog.Entry(at: now, event: .keyAdded, platform: "GitHub", name: "",
                                            detail: "pasted ghp_" + String(repeating: "Z", count: 36)), prevLine: nil) ?? ""
    check(!leak.contains("ZZZZZZZZ") && leak.contains("[masked]"), "audit: a key in a detail is masked")
}
