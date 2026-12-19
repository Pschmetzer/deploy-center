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
