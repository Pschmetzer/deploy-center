// Checks of ios/App/AuditRotation.swift and AuditTrail.swift (ideas 74 items 196, 258–260, 270, 278–280, 283, 314):
// monthly files, parts past the size limit, the chain across files, retention, the lock, and the new entries. Writes
// only to a fresh temporary folder.

import Foundation

func runAuditRotationTests() {
    let f = ISO8601DateFormatter()
    func at(_ s: String) -> Date { f.date(from: s)! }
    typealias R = AuditRotation

    // Names and order.
    check(R.name(.init(month: "2026-12", part: 1)) == "audit-2026-12.jsonl" && R.name(.init(month: "2026-12", part: 2)) == "audit-2026-12.2.jsonl",
          "rotation: one file per month, parts numbered")
    check(R.part(of: "audit-2026-13.jsonl") == nil && R.part(of: "audit-2026-12.1.jsonl") == nil && R.part(of: "notes.txt") == nil,
          "rotation: other names are not the log")
    check(R.ordered(["audit-2026-12.2.jsonl", "audit-2027-01.jsonl", "audit.jsonl", "audit-2026-12.jsonl", "x.json"])
          == ["audit.jsonl", "audit-2026-12.jsonl", "audit-2026-12.2.jsonl", "audit-2027-01.jsonl"], "rotation: legacy first, then month and part")

    // 258: the target file.
    check(R.target(sizes: [:], at: at("2026-12-05T10:00:00Z"), adding: 100) == "audit-2026-12.jsonl", "rotation: the first file")
    check(R.target(sizes: ["audit.jsonl": 10], at: at("2026-12-05T10:00:00Z"), adding: 100) == "audit-2026-12.jsonl", "rotation: after the legacy file, a month file")
    check(R.target(sizes: ["audit-2026-11.jsonl": 10], at: at("2026-12-01T00:00:00Z"), adding: 100) == "audit-2026-12.jsonl", "rotation: a new month, a new file (UTC)")
    check(R.target(sizes: ["audit-2026-12.jsonl": 4_999_950], at: at("2026-12-05T10:00:00Z"), adding: 100) == "audit-2026-12.2.jsonl", "rotation: past 5 MB a new part")
    check(R.target(sizes: ["audit-2027-01.jsonl": 10], at: at("2026-12-31T10:00:00Z"), adding: 100) == "audit-2027-01.jsonl", "rotation: a clock set back writes on in the newest file")

    // 259, 270: retention and the lock.
    let none = ManagedConfig.read(nil), longer = ManagedConfig.read(["auditRetentionDays": 400, "auditLogLocked": true])
    check(R.keepDays(user: nil, managed: none) == nil && R.keepDays(user: 90, managed: none) == 90 && R.keepDays(user: 7, managed: none) == nil,
          "retention: 90 or 365 by choice, else nothing expires")
    check(R.expired(["audit-2020-01.jsonl", "audit-2026-12.jsonl"], keepDays: nil, now: at("2026-12-01T00:00:00Z")).isEmpty, "retention: no period, nothing goes")
    check(R.keepDays(user: 90, managed: longer) == 400, "retention: the managed configuration only makes it longer")
    let names = ["audit.jsonl", "audit-2025-10.jsonl", "audit-2025-11.jsonl", "audit-2025-12.jsonl", "audit-2026-12.jsonl"]
    check(R.expired(names, keepDays: 365, now: at("2026-12-01T00:00:00Z")) == ["audit-2025-10.jsonl", "audit-2025-11.jsonl"],
          "retention: whole months that ended longer ago; legacy and the month still in reach stay")
    check(R.expired(["audit-2020-01.jsonl"], keepDays: 1, now: at("2026-12-01T00:00:00Z")).isEmpty, "retention: the newest file never goes")
    check(R.mayClear(none) && !R.mayClear(longer), "lock: auditLogLocked stops clearing")

    // 260, 314: the chain over three files, written by AuditTrail into a temporary folder.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("audit-rotation-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let berlin = TimeZone(identifier: "Europe/Berlin")!
    for (i, s) in ["2026-10-30T10:00:00Z", "2026-10-31T10:00:00Z", "2026-11-02T10:00:00Z", "2026-12-01T10:00:00Z", "2026-12-02T10:00:00Z"].enumerated() {
        let ok = AuditTrail.record(.init(at: at(s), event: .note, platform: "iPhone", name: "", detail: "line \(i + 1)"), in: dir, zone: berlin, keepDays: 3650)
        check(ok, "trail: line \(i + 1) written")
    }
    let files = AuditTrail.files(in: dir).map(\.lastPathComponent)
    check(files == ["audit-2026-10.jsonl", "audit-2026-11.jsonl", "audit-2026-12.jsonl"], "trail: three monthly files")
    let all = AuditTrail.read(dir)
    let c = AuditLog.verify(all)
    check(c.lines == 5 && c.ok && c.linked == 4 && c.seqGaps.isEmpty, "trail: the chain holds across the files")
    let nov = (try? String(contentsOf: dir.appendingPathComponent("audit-2026-11.jsonl"), encoding: .utf8)) ?? ""
    let oct = (try? String(contentsOf: dir.appendingPathComponent("audit-2026-10.jsonl"), encoding: .utf8)) ?? ""
    check(nov.contains(AuditLog.hash(ofLine: AuditLog.lastLine(oct) ?? "")), "trail: a month's first line names the last line before it")
    // 280, 283: the offset and the actor.
    check(all.contains(#""tz":"+01:00""#) && all.contains(#""by":"device""#), "trail: offset from UTC, and \"device\" when no login is known")
    // A changed line in the middle file breaks the chain at the next line.
    try? nov.replacingOccurrences(of: "line 3", with: "line X").write(to: dir.appendingPathComponent("audit-2026-11.jsonl"), atomically: true, encoding: .utf8)
    check(AuditLog.verify(AuditTrail.read(dir)).broken == [4], "trail: a change in one file shows at the next line")
    // Retention removes whole old months when writing.
    AuditTrail.record(.init(at: at("2027-12-15T10:00:00Z"), event: .note, platform: "iPhone", name: "", detail: "a year on"), in: dir, keepDays: 365)
    check(AuditTrail.files(in: dir).map(\.lastPathComponent) == ["audit-2026-12.jsonl", "audit-2027-12.jsonl"], "trail: months past retention are removed")
    check(!AuditTrail.clear(in: dir, managed: longer) && !AuditTrail.files(in: dir).isEmpty, "trail: a locked log is not cleared")
    check(AuditTrail.clear(in: dir, managed: none) && AuditTrail.files(in: dir).isEmpty, "trail: otherwise it is")

    // device.audit: the gate asks whether the next line would go in.
    check(AuditTrail.writable(in: dir) && !AuditTrail.writable(in: nil) && !AuditTrail.writable(in: dir.appendingPathComponent("gone")),
          "writable: a folder that takes files, not a missing one")
    check((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) == [], "writable: the probe leaves nothing")
    let broken = dir.appendingPathComponent("audit-2027-12.jsonl"), bytes = Data([0xc3, 0x28])
    try? bytes.write(to: broken)
    let wrote = AuditTrail.record(.init(at: at("2027-12-16T10:00:00Z"), event: .note, platform: "iPhone", name: "", detail: "after"), in: dir)
    check(!AuditTrail.writable(in: dir) && !wrote && (try? Data(contentsOf: broken)) == bytes, "writable: an unreadable log stops, and is not written over")
    try? FileManager.default.removeItem(at: broken)
    try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
    check(!AuditTrail.writable(in: dir), "writable: not in a folder that takes no file")
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

    // 280: offsets as text.
    check(AuditLog.offsetText(3600) == "+01:00" && AuditLog.offsetText(-19800) == "-05:30" && AuditLog.offsetText(0) == "+00:00", "offset: as +hh:mm")
    check(AuditLog.actor(login: " dev-one ") == "dev-one" && AuditLog.actor(login: "") == "device", "actor: the login, else device")

    // 196, 278, 279: the new entries.
    let ap = AuditLog.approvalSeen(project: "shop", platform: "Vercel", sha: "abab777abab777", approvals:
        [.init(user: "dev-two", via: "review on PR #30", url: nil, at: "2026-11-10T08:00:00Z")], need: 1, by: "dev-one", at: at("2026-11-10T09:00:00Z"))
    let apLine = AuditLog.line(ap, prevLine: nil) ?? ""
    check(apLine.contains(#""event":"approval.seen""#) && apLine.contains("dev-two (review on PR #30, 2026-11-10T08:00:00Z)") && apLine.contains(#""sha":"abab777abab777""#),
          "approval: who, how, when and the commit")
    check(AuditLog.approvalSeen(project: "shop", platform: "Vercel", sha: nil, approvals: [], need: 2, by: "", at: Date()).detail == "approvals 0/2: none",
          "approval: none is said")
    let paired = AuditLog.macPaired(via: "QR code", macHash: "0123456789abcdefXYZ", at: Date())
    check(paired.event == .macPaired && paired.detail == "Paired with a Mac via QR code (0123456789ab)", "paired: the Mac's hash, short, never a name")
    check(AuditLog.diagnosticsExported(lines: 14, at: Date()).detail == "Diagnostics shared (14 lines)", "diagnostics: only the count")
}
