// App tests: the journal is shortened without losing a line. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_journal_archive() {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("journal-archive-test-\(UUID().uuidString)")
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appendingPathComponent("journal.jsonl")
    // A script line with keys the app does not know, a broken line, then plain ones.
    let lines = ["{\"name\":\"a\",\"by\":\"cli\",\"prevHash\":null}", "not json"] + (1...8).map { "{\"name\":\"p\($0)\",\"prevHash\":\"h\($0)\"}" }
    let text = { (l: [String]) in l.joined(separator: "\n") + "\n" }
    let read = { (u: URL) in (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
    let now = Date(timeIntervalSince1970: 1_795_000_000)   // November 2026
    let archive = Journal.archiveURL(beside: file, now: now)
    expect("archive: named by month", archive.lastPathComponent, "journal-archive-2026-11.jsonl")

    try? text(lines).write(to: file, atomically: true, encoding: .utf8)
    expect("archive: lines left", Journal.trim(file, keep: 3, now: now) ?? -1, 3)
    expect("archive: newest stay byte for byte", read(file), text(Array(lines.suffix(3))))
    expect("archive: the rest moved byte for byte", read(archive), text(Array(lines.dropLast(3))))
    expect("archive: only the person reads it", ((try? fm.attributesOfItem(atPath: archive.path))?[.posixPermissions] as? Int) ?? 0, 0o600)

    Journal.trim(file, keep: 1, now: now)
    expect("archive: appended, nothing lost", read(archive) + read(file), text(lines))

    expect("archive: listed beside the journal", Journal.archives(beside: file).map(\.lastPathComponent), ["journal-archive-2026-11.jsonl"])
    // An entry that moved to an archive is still part of the history, once.
    let old = JournalEntry(at: Date(timeIntervalSince1970: 1_000), platform: "vercel", name: "archived-only", result: "live", seconds: nil, detail: nil)
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
    if let data = try? enc.encode(old) {
        let line = String(decoding: data, as: UTF8.self)
        let real = Journal.archiveURL(beside: Journal.url, now: now)
        try? fm.createDirectory(at: Journal.dir, withIntermediateDirectories: true)
        try? (line + "\n" + line + "\n").write(to: real, atomically: true, encoding: .utf8)
        expect("archive: read with the history, no duplicate", Journal.load(limit: .max).filter { $0.name == "archived-only" }.count, 1)
        try? fm.removeItem(at: real)
        // A limit that reaches into an archive takes its newest lines.
        let held = Journal.load(limit: .max).count
        let months = (1...3).compactMap { try? String(decoding: enc.encode(JournalEntry(at: Date(timeIntervalSince1970: Double($0)), platform: "vercel", name: "month-\($0)", result: "live", seconds: nil, detail: nil)), as: UTF8.self) }
        try? text(months).write(to: real, atomically: true, encoding: .utf8)
        expect("archive: the newest lines first", Journal.load(limit: held + 2).map(\.name).filter { $0.hasPrefix("month-") }, ["month-2", "month-3"])
        try? fm.removeItem(at: real)
    }

    // The archive cannot be written: the journal stays whole.
    try? text(lines).write(to: file, atomically: true, encoding: .utf8)
    try? fm.removeItem(at: archive)
    try? fm.createDirectory(at: archive, withIntermediateDirectories: true)
    expect("archive: failure moves nothing", Journal.trim(file, keep: 3, now: now) == nil, true)
    expect("archive: failure keeps every line", read(file), text(lines))
}
