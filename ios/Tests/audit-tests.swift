// Checks of ios/App/SHA256.swift and ios/App/AuditLog.swift: the published SHA-256 test vectors, the hash chain, masking,
// the CSV export. Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux) and, with
// AUDIT_OUT=<file>, writes a sample log there for tests/ios-rule-tests.sh to check with `deploys journal verify`.

import Foundation

func runAuditLogTests(writeTo out: String? = nil) {
    // FIPS 180-4 / NIST examples.
    check(SHA256.hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256: empty")
    check(SHA256.hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256: abc")
    check(SHA256.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
          == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "sha256: 448 bits (two blocks)")
    check(SHA256.hex(String(repeating: "a", count: 1_000_000))
          == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0", "sha256: one million a")
    check(SHA256.hex(String(repeating: "x", count: 55)).count == 64 && SHA256.hex(String(repeating: "x", count: 56)) != SHA256.hex(String(repeating: "x", count: 55)),
          "sha256: the padding edge (55 and 56 bytes)")
    check(SHA256.hex("grüße") == "8285d1ad84c6b6e475d3b50dbf90389c8c7a07a278d9ae46d5698cbe872e3834", "sha256: UTF-8 text (as shasum hashes it)")

    let t0 = Date(timeIntervalSince1970: 1_798_000_000.7)
    check(AuditLog.stamp(t0) == "2026-12-23T04:26:40Z", "audit: time in UTC, whole seconds")

    var text = ""
    let entries: [AuditLog.Entry] = [
        .init(at: t0, event: .keyAdded, platform: "Vercel", name: "", detail: "Key added for team-one"),
        .init(at: t0 + 60, event: .deployStarted, platform: "Vercel", name: "shop-web", detail: "Started from the iPhone", by: "dev-one"),
        .init(at: t0 + 120, event: .refused, platform: "Render", name: "shop-api", detail: "Freeze until 2027-01-02 (team rule)"),
        .init(at: t0 + 180, event: .rollbackStarted, platform: "Vercel", name: "shop-web", detail: "token=abcd1234efgh5678ijkl9012 in the reason", by: "dev-one"),
        .init(at: t0 + 240, event: .cancelled, platform: "GitHub", name: "shop-docs", detail: "line one\nline two"),
    ]
    for e in entries { if let t = AuditLog.appending(e, to: text) { text = t } }
    let lines = text.split(separator: "\n").map(String.init)
    check(lines.count == 5 && text.hasSuffix("\n"), "audit: one line per entry, newline at the end")
    let first = (try? JSONSerialization.jsonObject(with: Data(lines[0].utf8))) as? [String: Any] ?? [:]
    check(first["prevHash"] is NSNull && first["seconds"] is NSNull, "audit: the first line has prevHash null, seconds null")
    check(first["source"] as? String == "iphone" && first["event"] as? String == "key.added" && first["result"] as? String == "note",
          "audit: source, event code and journal result")
    let second = (try? JSONSerialization.jsonObject(with: Data(lines[1].utf8))) as? [String: Any] ?? [:]
    check(second["prevHash"] as? String == SHA256.hex(lines[0] + "\n"), "audit: prevHash is the SHA-256 of the line before with its newline")
    check(second["result"] as? String == "other" && second["by"] as? String == "dev-one", "audit: a start is 'other', with who")
    check(!lines[3].contains("abcd1234efgh5678ijkl9012"), "audit: a token in a detail is masked")
    check(!lines[4].contains("\\n") && lines[4].contains("line one line two"), "audit: a detail stays on one line")
    check(AuditLog.Event.allCases.allSatisfy { ["other", "rollback", "cancelled", "skipped", "forced", "note"].contains($0.result) },
          "audit: every result is a word deploys journal knows")
    check(Set(AuditLog.Event.allCases.map(\.rawValue)).count == AuditLog.Event.allCases.count, "audit: event codes are unique")

    let ok = AuditLog.verify(text)
    check(ok.ok && ok.lines == 5 && ok.linked == 4 && ok.unlinked == 0, "audit: an untouched log verifies")
    check(AuditLog.summary(ok).contains("No broken link"), "audit: the summary says so")
    check(AuditLog.summary(AuditLog.verify("")).hasPrefix("No entries"), "audit: an empty log")

    var changed = lines; changed[2] = changed[2].replacingOccurrences(of: "shop-api", with: "shop-apx")
    let bad = AuditLog.verify(changed.joined(separator: "\n") + "\n")
    check(bad.broken == [4] && !bad.ok, "audit: a changed line breaks the link after it")
    check(AuditLog.summary(bad).contains("line 4"), "audit: the summary names the line")
    var removed = lines; removed.remove(at: 1)
    check(AuditLog.verify(removed.joined(separator: "\n") + "\n").broken == [2], "audit: a removed line breaks the link")

    let trimmed = AuditLog.trimmed(text, keep: 3)
    check(trimmed.split(separator: "\n").count == 3 && AuditLog.verify(trimmed).ok, "audit: shortened from the front, it still verifies")
    check(AuditLog.trimmed(text, keep: 10) == text, "audit: nothing to shorten")

    let cut = String(text.dropLast())
    if let more = AuditLog.appending(entries[0], to: cut) {
        check(AuditLog.verify(more).ok && more.split(separator: "\n").count == 6, "audit: a last line without newline is ended first")
    } else { check(false, "audit: appending to a cut file") }

    let csv = AuditLog.csv(text)
    check(csv.hasPrefix("at,event,result,platform,name,by,detail\n") && csv.split(separator: "\n").count == 6, "audit: CSV with a header")
    check(AuditLog.csvField("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"" && AuditLog.csvField("-1") == "\"'-1\"",
          "audit: CSV fields cannot start a formula")
    check(AuditLog.rows("not json\n").isEmpty, "audit: an unreadable line is skipped in the export")
    check(AuditLog.verify("x\n{}\n").unreadable == [1], "audit: an unreadable line is named")
    // 282: a clock set back shows, the chain still holds.
    check(ok.backwards.isEmpty && !AuditLog.summary(ok).contains("goes back"), "audit 282: times in order, nothing said")
    var log = ""
    for (i, sec) in [0, 120, 60, 180].enumerated() {
        log = AuditLog.appending(.init(at: t0.addingTimeInterval(Double(sec)), event: .note, platform: "iPhone", name: "", detail: "n\(i)"), to: log) ?? log
    }
    let back = AuditLog.verify(log)
    check(back.ok && back.backwards == [3], "audit 282: the line whose time is before the one above is named, the chain still holds")
    check(AuditLog.summary(back).contains("The time goes back at line 3"), "audit 282: the summary says the clock went back")
    // 281: a count next to the time; a missing line shows as a jump even where the chain is shortened from the front.
    check(lines.enumerated().allSatisfy { AuditLog.seq(of: $0.element) == $0.offset + 1 }, "audit 281: seq counts 1, 2, 3 …")
    check(lines.allSatisfy { ((try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any])?["v"] as? Int == 1 }, "audit 317: every line says its format, v 1")
    check(ok.seqGaps.isEmpty, "audit 281: no jump in an untouched log")
    var swapped = lines; swapped.swapAt(1, 2)
    check(!AuditLog.verify(swapped.joined(separator: "\n") + "\n").seqGaps.isEmpty, "audit 281: two lines swapped show as a jump")
    check(AuditLog.verify(trimmed).seqGaps.isEmpty && AuditLog.seq(of: AuditLog.lastLine(trimmed)) == 5, "audit 281: shortened from the front, the count goes on")
    let old = #"{"at":"2026-01-01T00:00:00Z","event":"note","prevHash":null}"#
    if let next = AuditLog.appending(entries[0], to: old + "\n") {
        check(AuditLog.seq(of: AuditLog.lastLine(next)) == 1 && AuditLog.verify(next).seqGaps.isEmpty, "audit 281: after a line without seq the count starts at 1")
    } else { check(false, "audit 281: appending after an older line") }
    let jump = AuditLog.verify(removed.joined(separator: "\n") + "\n")
    check(jump.seqGaps == [2] && AuditLog.summary(jump).contains("The link before line 2"), "audit 281: a removed line is also a jump in the count")
    // 266: what travels with an export.
    let m = AuditLog.manifest(text, device: "a1b2c3d4e5f6", appVersion: "1.2.3")
    check(m.lines == 5 && m.from == "2026-12-23T04:26:40Z" && m.to == "2026-12-23T04:30:40Z" && m.firstSeq == 1 && m.lastSeq == 5 && m.chainOK,
          "audit 266: the manifest has the span, the count and the chain")
    check(m.firstHash == SHA256.hex(lines[0] + "\n") && m.lastHash == SHA256.hex(lines[4] + "\n"), "audit 266: the chain's first and last hash")
    let mj = (try? JSONSerialization.jsonObject(with: Data(AuditLog.manifestJSON(m, exportedAt: t0).utf8))) as? [String: Any] ?? [:]
    check(mj["kind"] as? String == "deploy-center-audit-export" && mj["device"] as? String == "a1b2c3d4e5f6" && mj["chainOK"] as? Bool == true
          && mj["appVersion"] as? String == "1.2.3" && mj["source"] as? String == "iphone", "audit 266: the manifest as JSON")
    check(!AuditLog.manifest(changed.joined(separator: "\n") + "\n", device: "x", appVersion: "1").chainOK, "audit 266: a broken chain says so")
    let empty = AuditLog.manifest("", device: "x", appVersion: "1")
    check(empty.lines == 0 && empty.from == nil && empty.firstHash == nil, "audit 266: an empty log")

    let long = AuditLog.line(.init(at: t0, event: .note, platform: "iPhone", name: "", detail: String(repeating: "w", count: 2000)), prevLine: nil) ?? ""
    check(long.count < 800, "audit: a long detail is cut")

    if let out { check((try? text.write(toFile: out, atomically: true, encoding: .utf8)) != nil, "audit: sample log written for deploys journal verify") }
}

/// IDEEN-74 315, 316: the CLI (`deploys audit verify --json`, tests/x/audit.sh) and this app read the same chain files in
/// ios/Tests/fixtures/audit/chain the same way: lines, linked, unlinked and the broken places, as cases.json says.
func runAuditChainTests(fixtures: String) {
    let dir = URL(fileURLWithPath: fixtures).appendingPathComponent("audit/chain")
    guard let d = try? Data(contentsOf: dir.appendingPathComponent("cases.json")),
          let cases = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "audit chain: cases.json reads"); return
    }
    for c in cases {
        let file = c["file"] as? String ?? "?", want = c["want"] as? [String: Any] ?? [:]
        guard let text = try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8) else { check(false, "audit chain: \(file) reads"); continue }
        let got = AuditLog.verify(text)
        let same = got.lines == want["lines"] as? Int && got.linked == want["linked"] as? Int && got.unlinked == want["unlinked"] as? Int
            && got.broken == (want["broken"] as? [Int] ?? [-1])
        check(same, "audit chain: \(file) as the CLI reads it (\(got.lines) lines, \(got.linked) linked, \(got.unlinked) unlinked, broken \(got.broken))")
    }
}


/// IDEEN-74 308: the SHA of a commit is written, its title only with the setting on.
func runAuditPrivacyTests() {
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    let e = AuditLog.Entry(at: at, event: .deployStarted, platform: "Vercel", name: "shop",
                           detail: "Started: Price change for Acme Corp", sha: "3F2A9C1D", commitTitle: "Price change for Acme Corp\nmore text")
    func obj(_ l: String?) -> [String: Any] {
        (l.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]) ?? [:]
    }
    let off = obj(AuditLog.line(e, prevLine: nil))
    check(off["sha"] as? String == "3f2a9c1d", "audit 308: the SHA is written, lower case")
    check(off["commitTitle"] == nil, "audit 308: no title by default")
    check(off["detail"] as? String == "Started: [commit title not logged]", "audit 308: a detail quoting the title has it replaced")
    let on = obj(AuditLog.line(e, prevLine: nil, titles: true))
    check(on["commitTitle"] as? String == "Price change for Acme Corp", "audit 308: with the setting, the first line of the title")
    check(on["detail"] as? String == "Started: Price change for Acme Corp", "audit 308: with the setting, the detail as it is")
    var bad = e; bad.sha = "not a sha"
    check(obj(AuditLog.line(bad, prevLine: nil))["sha"] == nil, "audit 308: a word that is no SHA is not written")
    check(AuditLog.commitSHA("abc12") == nil && AuditLog.commitSHA(String(repeating: "a", count: 41)) == nil, "audit 308: 7 to 40 digits")
    var short = e; short.commitTitle = "x"; short.detail = "x marks"
    check(obj(AuditLog.line(short, prevLine: nil))["detail"] as? String == "x marks", "audit 308: a title under 3 characters is not hunted for")
    let l1 = AuditLog.line(e, prevLine: nil)!, l2 = AuditLog.line(e, prevLine: l1)!
    check(AuditLog.verify(l1 + "\n" + l2 + "\n").ok, "audit 308: lines with a SHA keep their chain")
    check(AuditLog.titlesKey == "auditLogCommitTitles", "audit 308: the setting's key")
}

/// IDEEN-74 311, 325–330: the entries beyond a deploy.
func runAuditEventTests() {
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    func obj(_ l: String?) -> [String: Any] {
        (l.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]) ?? [:]
    }
    // 311: a broken chain, a restart that names it, and the log goes on.
    var text = ""
    for i in 0..<4 {
        text = AuditLog.appending(AuditLog.Entry(at: at.addingTimeInterval(Double(i)), event: .note, platform: "iPhone", name: "shop", detail: "line \(i + 1)"), to: text)!
    }
    check(AuditLog.restartEntry(for: text, at: at) == nil, "audit 311: an intact chain needs no restart")
    var lines = text.split(separator: "\n").map(String.init)
    lines[1] = lines[1].replacingOccurrences(of: "line 2", with: "line two")
    text = lines.joined(separator: "\n") + "\n"
    check(AuditLog.verify(text).broken == [3], "audit 311: the changed line breaks the link before line 3")
    guard let r = AuditLog.restartEntry(for: text, at: at.addingTimeInterval(10), device: "abc") else { check(false, "audit 311: a restart"); return }
    check(r.event == .chainRestarted && r.brokenAt == [3] && r.detail.contains("line 3"), "audit 311: the restart names line 3")
    text = AuditLog.appending(r, to: text)!
    check(obj(AuditLog.lastLine(text))["brokenAt"] as? [Int] == [3], "audit 311: brokenAt is written")
    text = AuditLog.appending(AuditLog.Entry(at: at.addingTimeInterval(11), event: .note, platform: "iPhone", name: "shop", detail: "after"), to: text)!
    let c = AuditLog.verify(text)
    check(!c.ok && c.broken == [3] && c.noted == [3] && c.restarts == [5], "audit 311: still broken, but noted at line 5")
    check(c.linked == 4, "audit 311: the lines after the restart link on")
    check(AuditLog.restartEntry(for: text, at: at) == nil, "audit 311: a noted break is not noted twice")
    check(AuditLog.summary(c).contains("noted it at line 5"), "audit 311: the summary says it was noted")
    var fake = text
    fake = AuditLog.appending(AuditLog.Entry(at: at, event: .chainRestarted, platform: "iPhone", name: "", detail: "", brokenAt: [2]), to: fake)!
    check(AuditLog.verify(fake).noted == [3], "audit 311: a restart naming an intact line notes nothing")
    check(obj(AuditLog.lastLine(AuditLog.appending(r, to: "")!))["brokenSeq"] as? [Int] == [3], "audit 311: the break is also named by its seq")
    // Shortened from the front (the 5,000-line limit): the break moves to line 2, the note still finds it by seq.
    let short = AuditLog.trimmed(text, keep: 5)
    let cs = AuditLog.verify(short)
    check(cs.broken == [2] && cs.noted == [2] && AuditLog.restartEntry(for: short, at: at) == nil, "audit 311: a note survives shortening")
    // A second break after the note: both said.
    var two = text.split(separator: "\n").map(String.init)
    two.append(AuditLog.line(AuditLog.Entry(at: at.addingTimeInterval(12), event: .note, platform: "iPhone", name: "", detail: "x"), prevLine: two[5])!)
    two[5] = two[5].replacingOccurrences(of: "after", with: "later")
    let c2 = AuditLog.verify(two.joined(separator: "\n") + "\n")
    check(c2.broken == [3, 7] && c2.noted == [3], "audit 311: one noted, one not")
    check(AuditLog.summary(c2).contains("noted a break at line 5. Not noted by the app: line 7."), "audit 311: the summary names both")
    // A restart whose own link fails notes nothing.
    var bad = text.split(separator: "\n").map(String.init)
    bad.append(AuditLog.line(AuditLog.Entry(at: at, event: .chainRestarted, platform: "iPhone", name: "", detail: "", brokenAt: [3], brokenSeq: [3]), prevLine: "not the last line")!)
    var c3 = AuditLog.verify(Array(bad[0..<4]).joined(separator: "\n") + "\n" + bad[6] + "\n")
    check(c3.noted.isEmpty, "audit 311: a restart that is itself not linked notes nothing")
    c3 = AuditLog.verify(text)
    check(c3.noted == [3], "audit 311: the linked one does")
    // 325
    check(AuditLog.appUpdated(from: "1.4.0", to: "1.5.0", at: at)?.detail == "1.4.0 → 1.5.0", "audit 325: old → new")
    check(AuditLog.appUpdated(from: nil, to: "1.5.0", at: at) == nil && AuditLog.appUpdated(from: "1.5.0", to: "1.5.0", at: at) == nil,
          "audit 325: a new install or no change writes nothing")
    // 326
    let m = AuditLog.managedChanged(old: ["readonly": "false", "apiToken": "tok-old", "allowDeploy": "true"],
                                    new: ["readonly": "true", "apiToken": "tok-new", "region": "eu"], secret: ["region"], at: at)
    check(m?.detail == "allowDeploy: true → –; apiToken (value not logged); readonly: false → true; region (value not logged)",
          "audit 326: the keys, values only of the ones that are no secret")
    check(!(m?.detail.contains("tok-") ?? true), "audit 326: a token's value never")
    check(AuditLog.managedChanged(old: ["a": "1"], new: ["a": "1"], at: at) == nil, "audit 326: nothing changed")
    let cred = AuditLog.managedChanged(old: ["authorization": "old-value"], new: ["authorization": "new-value", "dbDsn": "x", "clientCredential": "y"], at: at)
    check(cred?.detail == "authorization (value not logged); clientCredential (value not logged); dbDsn (value not logged)", "audit 326: credential names hide both values")
    // 327, 328
    let t = AuditLog.teamLoaded(repo: "acme/platform-config", sha: "ABCDEF1234567890", at: at)
    check(t.detail == "deploy-center.json from acme/platform-config at abcdef123456" && t.teamFile == "abcdef1234567890", "audit 327: repo and commit")
    check(obj(AuditLog.line(t, prevLine: nil))["teamFile"] as? String == "abcdef1234567890", "audit 327: teamFile is written")
    check(AuditLog.teamLoaded(repo: "acme/x", sha: "main", at: at).teamFile == nil, "audit 327: a branch name is no SHA")
    let d = AuditLog.withRules(AuditLog.Entry(at: at, event: .deployStarted, platform: "Vercel", name: "shop", detail: ""), teamFile: "0123abc")
    check(obj(AuditLog.line(d, prevLine: nil))["teamFile"] as? String == "0123abc", "audit 328: a deploy carries the rules' commit")
    // 329, 330
    check(AuditLog.observerChanged(on: true, from: "managed configuration", at: at).detail == "Observer mode on (managed configuration)", "audit 329")
    check(AuditLog.lockChanged("App lock", on: false, at: at).detail == "App lock OFF" && AuditLog.lockChanged("App lock", on: false, at: at).event == .lockChanged,
          "audit 330: switching the lock off is said plainly")
}

/// IDEEN-74 306, 307, 310, 336: per month, the demo log, the start check, one project's export.
func runAuditExtrasTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15
    let demo = AuditLog.demo(now: now)
    let c = AuditLog.verify(demo)
    check(c.ok && c.lines == 7 && c.linked == 6, "audit 307: the demo log has 7 entries and a chain that holds")
    check(!demo.contains("@") && AuditLog.rows(demo).allSatisfy { ["shop-web", "shop-api", ""].contains($0.name) }, "audit 307: invented projects only")
    // The log screen's filter and search.
    let all = AuditLog.rows(demo)
    let show = { (period: AuditLog.Period, event: String, project: String, search: String) in
        AuditLog.filtered(all, period: period, event: event, project: project, search: search, now: now, calendar: Calendar(identifier: .gregorian))
    }
    check(show(.all, "", "", "") == all, "audit filter: nothing chosen shows all")
    check(!show(.all, "", "shop-web", "").isEmpty && show(.all, "", "shop-web", "").allSatisfy { $0.name == "shop-web" }, "audit filter: one project")
    check(show(.all, "incident.started", "", "").map(\.event) == ["incident.started"], "audit filter: one action")
    check(show(.all, "", "", "SHOP-API").allSatisfy { $0.name == "shop-api" } && !show(.all, "", "", "SHOP-API").isEmpty, "audit filter: search ignores case")
    check(show(.all, "", "", "no-such-words").isEmpty, "audit filter: a search without a hit")
    // 306
    var t = demo
    t = AuditLog.appending(AuditLog.Entry(at: Date(timeIntervalSince1970: 1_798_000_000), event: .note, platform: "iPhone", name: "", detail: "older"), to: t)!
    let m = AuditLog.perMonth(t + "not json\n")
    check(m.map(\.month) == ["2026-12", "2027-01"], "audit 306: the months, oldest first")
    check(m.last?.total == 7 && m.first?.total == 1, "audit 306: totals per month")
    check(m.last?.byEvent["incident.started"] == 1 && m.first?.byEvent["note"] == 1, "audit 306: per event")
    check(AuditLog.perMonth("").isEmpty, "audit 306: no entries")
    // 310
    check(AuditLog.startCheck("") == (true, "Audit log: no entries yet."), "audit 310: empty")
    check(AuditLog.startCheck(demo) == (true, "Audit log: 7 entries, the chain holds."), "audit 310: intact")
    var ls = demo.split(separator: "\n").map(String.init)
    ls[2] = ls[2].replacingOccurrences(of: "approval.missing", with: "approval.changed")
    let broken = ls.joined(separator: "\n") + "\n"
    let b = AuditLog.startCheck(broken)
    check(!b.ok && b.text.contains("before line 4") && b.text.contains("changed or removed"), "audit 310: broken")
    let noted = AuditLog.appending(AuditLog.restartEntry(for: broken, at: now)!, to: broken)!
    let n = AuditLog.startCheck(noted)
    check(!n.ok && n.text.contains("noted, the log goes on"), "audit 310: broken but noted")
    // 336
    let x = AuditLog.export(project: "shop-api", from: demo)
    check(x.lineNumbers == [3, 5, 6, 7], "audit 336: the project's lines and where they are")
    check(x.text.split(separator: "\n").count == 4 && x.text.hasSuffix("\n"), "audit 336: the lines, one each")
    let full = demo.split(separator: "\n").map(String.init)
    check(zip(x.lineNumbers, x.hashes).allSatisfy { AuditLog.hash(ofLine: full[$0.0 - 1]) == $0.1 }, "audit 336: each hash is the full log's line")
    check(!AuditLog.verify(x.text).ok, "audit 336: the part's chain does not hold on its own (said in the manifest)")
    let mj = AuditLog.exportManifestJSON(x, project: "shop-api", full: AuditLog.manifest(demo, device: "abc", appVersion: "1.0"), exportedAt: now)
    let mo = (try? JSONSerialization.jsonObject(with: Data(mj.utf8))) as? [String: Any]
    check(mo?["kind"] as? String == "deploy-center-audit-export-project" && mo?["lines"] as? Int == 4
          && (mo?["fullLog"] as? [String: Any])?["chainOK"] as? Bool == true, "audit 336: the manifest")
    check(AuditLog.export(project: "nope", from: demo).lineNumbers.isEmpty, "audit 336: an unknown project")
    // The audit view: by day of the phone's time zone, newest first.
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 3600)!
    func row(_ at: String, _ detail: String) -> AuditLog.Row { .init(at: at, event: "note", result: "note", platform: "iPhone", name: "", by: "", detail: detail) }
    let byDay = AuditLog.days([row("2027-01-13T10:00:00Z", "a"), row("2027-01-14T23:30:00Z", "b"), row("", "c"),
                               row("2027-01-15T08:00:00Z", "d"), row("2027-01-15T08:00:00Z", "e")], calendar: cal)
    check(byDay.map { $0.rows.map(\.detail) } == [["e", "d", "b"], ["a"], ["c"]], "audit view: newest first, 23:30 UTC is the next day here, no time last")
    check(byDay.map { $0.day.map { cal.component(.day, from: $0) } } == [15, 13, nil], "audit view: one block per day")
    check(AuditLog.days([], calendar: cal).isEmpty, "audit view: no entries, no days")
    let noon = ISO8601DateFormatter().date(from: "2027-01-15T12:00:00Z")!
    check(AuditLog.today([row("2027-01-14T23:30:00Z", "b"), row("2027-01-13T10:00:00Z", "a"), row("", "c")], now: noon, calendar: cal).map(\.detail) == ["b"],
          "audit view: today is the phone's day, no time is not today")
    let why = AuditLog.refusal("deploy refused: freeze.active, approval.missing; policy 3f2a9c1d4e5b")
    check(why?.codes == ["freeze.active", "approval.missing"] && why?.version == "3f2a9c1d4e5b", "audit view: a refusal's codes and version")
    check(AuditLog.refusal("Waiting for approval: 0 of 1") == nil && AuditLog.refusal("the key was refused: a; policy b") == nil
          && AuditLog.refusal("deploy refused: ; policy b") == nil, "audit view: any other detail is no refusal")
    let row = AuditLog.rows(AuditLog.appending(.init(at: noon, event: .deployStarted, platform: "Vercel", name: "shop-web", detail: "x",
                                                      ticket: "ABC-12", sha: "9b1d2e4", teamFile: "3f2a9c1d4e5b"), to: "") ?? "").first
    check(row?.sha == "9b1d2e4" && row?.ticket == "ABC-12" && row?.teamFile == "3f2a9c1d4e5b", "audit view: the row keeps what the entry's screen shows")
    func key(_ old: String?, _ new: String) -> AuditLog.Entry? { AuditLog.keyChanged(platform: "Render", old: old, new: new, at: noon) }
    let one = "made-up-key-one", two = "made-up-key-two"
    check(key(nil, one)?.event == .keyAdded && key(one, "")?.event == .keyRemoved && key(one, two)?.event == .keyReplaced, "audit: key events")
    check(key(one, one) == nil && key(nil, "") == nil, "audit: an unchanged key writes nothing")
    let line = key(one, two).flatMap { AuditLog.line($0, prevLine: nil) } ?? ""
    check(line.contains(KeyPolicy.fingerprint(two)) && !line.contains("made-up-key"), "audit: a key event names fingerprints, never the key")
    check(AuditLog.Event.allCases.allSatisfy { AuditLog.title($0.rawValue) != $0.rawValue } && AuditLog.title("new.thing") == "new.thing", "audit view: every known event has words")
}
