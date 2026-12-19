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

    let long = AuditLog.line(.init(at: t0, event: .note, platform: "iPhone", name: "", detail: String(repeating: "w", count: 2000)), prevLine: nil) ?? ""
    check(long.count < 800, "audit: a long detail is cut")

    if let out { check((try? text.write(toFile: out, atomically: true, encoding: .utf8)) != nil, "audit: sample log written for deploys journal verify") }
}
