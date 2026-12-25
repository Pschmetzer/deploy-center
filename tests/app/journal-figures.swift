// App tests: the figures from the journal (grid across time zones and the clock change, the heat map's
// blocks, month report, postmortem), comments beside the journal and the CSV. All names are made up, instants and zones are fixed. Called from
// tests/app/main.swift.

import Foundation

private func calendar(_ zone: String, firstWeekday: Int = 2) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone) ?? .gmt
    c.firstWeekday = firstWeekday
    return c
}

private func entry(_ at: Double, _ name: String = "shop", _ result: String = "live", _ detail: String? = nil) -> JournalEntry {
    JournalEntry(at: Date(timeIntervalSince1970: at), platform: "vercel", name: name, result: result, seconds: nil, detail: detail)
}

@MainActor func suite_journal_figures() {
    journalGrid()
    journalMonthReport()
    journalPostmortem()
    journalComments()
    journalCSV()
}

@MainActor private func journalGrid() {
    let berlin = calendar("Europe/Berlin")
    // Sunday 2027-03-28, the clock jumps from 02:00 to 03:00: 00:59:59 UTC is 01:59:59, one second later is 03:00.
    let spring = JournalStats.grid([entry(1_806_195_599), entry(1_806_195_600, "shop", "failed")], calendar: berlin)
    expect("grid: before the spring change", spring[1]?[1]?.all ?? 0, 1)
    expect("grid: after it, the hour that was skipped stays empty", "\(spring[1]?[2]?.all ?? 0) \(spring[1]?[3]?.failed ?? 0)", "0 1")
    // Sunday 2026-10-25, 02:30 happens twice (00:30 and 01:30 UTC).
    let autumn = JournalStats.grid([entry(1_792_888_200), entry(1_792_891_800)], calendar: berlin)
    expect("grid: the hour that happens twice counts both", autumn[1]?[2]?.all ?? 0, 2)
    // Monday 23:30 UTC on 2026-11-30 is already Tuesday in Berlin.
    let night = [entry(1_796_081_400)]
    expect("grid: the weekday of the calendar's zone", "\(JournalStats.grid(night, calendar: berlin)[3]?[0]?.all ?? 0) \(JournalStats.grid(night, calendar: calendar("UTC"))[2]?[23]?.all ?? 0)", "1 1")
    expect("grid: a preview is no deploy that counts", JournalStats.grid([entry(1_800_000_000, "shop", "preview")], calendar: berlin).isEmpty, true)
    let firstSunday = JournalStats.grid(night, calendar: calendar("UTC", firstWeekday: 1))
    expect("grid: keyed by Calendar's weekday numbers whatever the first weekday is", firstSunday[2]?[23]?.all ?? 0, 1)

    var g: [Int: [Int: (all: Int, failed: Int)]] = [:]
    g[2] = [0: (1, 0), 5: (1, 1), 6: (2, 0), 23: (4, 2)]
    let monday = JournalStats.blocks(g, firstWeekday: 2), sunday = JournalStats.blocks(g, firstWeekday: 1), saturday = JournalStats.blocks(g, firstWeekday: 7)
    expect("heat: Monday first", monday.order, [2, 3, 4, 5, 6, 7, 1])
    expect("heat: Sunday first", sunday.order, [1, 2, 3, 4, 5, 6, 7])
    expect("heat: Saturday first", saturday.order, [7, 1, 2, 3, 4, 5, 6])
    expect("heat: hours 0-5, 6-11, 12-17, 18-23", monday.cells[0].map { "\($0.0)/\($0.1)" }, ["2/1", "2/0", "0/0", "4/2"])
    expect("heat: the row moves with the first weekday", sunday.cells[1].map { $0.0 }, [2, 2, 0, 4])
}

@MainActor private func journalMonthReport() {
    // 2026-11-30 23:30 UTC belongs to December in Berlin and to November in UTC.
    let list = [entry(1_796_081_400, "shop", "failed"), entry(1_796_081_401, "blog", "rollback")]
    let december = Date(timeIntervalSince1970: 1_796_500_000)
    let berlin = JournalStats.monthReport(list, month: december, calendar: calendar("Europe/Berlin"), mask: { $0 == "shop" ? "Atlas" : $0 })
    expect("month report: the month of the calendar's zone", berlin.contains("- " + L("Deploys: 2", "Deploys: 2")), true)
    expect("month report: rolled back", berlin.contains("- " + L("Rolled back: 1", "Zurückgerollt: 1")), true)
    expect("month report: the failing project, masked", berlin.contains("- Atlas: 1") && !berlin.contains("shop"), true)
    let utc = JournalStats.monthReport(list, month: december, calendar: calendar("UTC"))
    expect("month report: nothing that month", utc.contains("- " + L("Deploys: 0", "Deploys: 0")), true)
    expect("month report: then no list of failures", utc.contains("## "), false)
}

@MainActor private func journalPostmortem() {
    var e = entry(1_800_000_000, "shop", "failed", "build failed for shop")
    e.note = "seen by Sam"
    let text = JournalStats.postmortem(e, mask: { _ in "Atlas" }, scrub: { $0.replacingOccurrences(of: "shop", with: "Atlas") })
    expect("postmortem: the title, masked", text.components(separatedBy: "\n").first ?? "", "# " + L("Postmortem: Atlas", "Postmortem: Atlas"))
    expect("postmortem: platform", text.contains("- " + L("Platform", "Plattform") + ": vercel"), true)
    expect("postmortem: result", text.contains("- " + L("Result", "Ergebnis") + ": " + e.kind.title), true)
    expect("postmortem: detail scrubbed", text.contains("- " + L("Detail", "Detail") + ": build failed for Atlas"), true)
    expect("postmortem: note", text.contains("- " + L("Note", "Notiz") + ": seen by Sam"), true)
    expect("postmortem: the four parts to fill in", text.components(separatedBy: "\n").filter { $0.hasPrefix("## ") }.count, 4)
    let bare = JournalStats.postmortem(entry(1_800_000_000, "shop", "rollback"))
    expect("postmortem: no empty detail or note line",
           bare.contains("- " + L("Detail", "Detail")) || bare.contains("- " + L("Note", "Notiz")), false)
}

/// A comment lives in journal-notes.json (it replaced `withNote`): the journal's bytes never change with it,
/// so keys the app does not know, odd spacing and two lines with one id all stay.
@MainActor private func journalComments() {
    let fm = FileManager.default
    Journal.flush()
    let before = try? Data(contentsOf: Journal.url), notesBefore = try? Data(contentsOf: Journal.notesURL)
    defer {
        Journal.flush()
        if let before { try? before.write(to: Journal.url) } else { try? fm.removeItem(at: Journal.url) }
        if let notesBefore { try? notesBefore.write(to: Journal.notesURL) } else { try? fm.removeItem(at: Journal.notesURL) }
    }
    let line = #"{"at":"2027-01-15T08:00:00Z",  "platform":"vercel","name":"shop","result":"live","seconds":60,"future":{"a":[1,2]},"prevHash":"abc"}"#
    let original = Data((line + "\n" + line + "\n").utf8)
    try? fm.createDirectory(at: Journal.dir, withIntermediateDirectories: true)
    try? original.write(to: Journal.url)
    try? fm.removeItem(at: Journal.notesURL)

    let both = Journal.load(limit: 10).filter { $0.name == "shop" && $0.at.timeIntervalSince1970 == 1_800_000_000 }
    expect("comment: two lines with one id are two entries", "\(both.count) \(Set(both.map(\.id)).count)", "2 1")
    guard let id = both.first?.id else { return }
    Journal.setNote(id, "  Hotfix  ")
    Journal.flush()
    expect("comment: the journal is byte for byte as before", (try? Data(contentsOf: Journal.url)) == original, true)
    expect("comment: both lines with that id show it", Journal.load(limit: 10).filter { $0.id == id }.map { $0.note ?? "" }, ["Hotfix", "Hotfix"])
    Journal.setNote(id, "")
    Journal.flush()
    expect("comment: an empty text takes it away", Journal.load(limit: 10).filter { $0.id == id }.compactMap(\.note), [])
    expect("comment: still the same journal", (try? Data(contentsOf: Journal.url)) == original, true)

    // Moving old lines to the archive keeps them byte for byte too.
    let dir = fm.temporaryDirectory.appendingPathComponent("dc-trim-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("journal.jsonl"), now = Date(timeIntervalSince1970: 1_800_000_000)
    try? original.write(to: file)
    Journal.trim(file, keep: 1, now: now)
    let moved = ((try? Data(contentsOf: Journal.archiveURL(beside: file, now: now))) ?? Data()) + ((try? Data(contentsOf: file)) ?? Data())
    expect("trim: unknown keys and spacing survive the move", moved == original, true)
}

@MainActor private func journalCSV() {
    for start in ["=", "+", "-", "@", "\t", "\r", "\r\n", "=\u{301}"] {
        let csv = Journal.csv([entry(1_800_000_000, start + "cmd")])
        expect("csv: a name starting with \(start.unicodeScalars.map { $0.value }) is no formula", csv.contains("\"'" + start + "cmd\""), true)
    }
    let csv = Journal.csv([entry(1_800_000_000, "shop", "failed", "first\nsecond, \"third\"")])
    expect("csv: a line break, a comma and quotes stay inside their cell", csv.contains("\"first\nsecond, \"\"third\"\"\""), true)
    expect("csv: a harmless text stays as it is", Journal.csv([entry(1_800_000_000, "a=b")]).contains("\"a=b\""), true)
}
