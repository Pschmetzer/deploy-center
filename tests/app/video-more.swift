// The video editor's further tools (app/VideoMore*.swift): choosing several clips, the source preview, comparing,
// scheduled exports and the background behind a person.
import AppKit
import AVFoundation

@MainActor func suite_video_more() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-more-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    moreSelection(dir)
    moreInsert(dir)
    moreCompare(dir)
    moreSchedule()
}

@MainActor private func moreCut(_ dir: URL, _ ids: [String]) -> VideoProject {
    let u = dir.appendingPathComponent("\(UUID().uuidString).json")
    let cuts = ids.map { ["id": $0, "source": "\($0).mp4", "in_seconds": 0.0, "out_seconds": 4.0] as [String: Any] }
    try! VideoProject.write(["version": "1.0", "cuts": cuts], to: u)
    return VideoProject(path: u.path)
}

@MainActor private func moreSelection(_ dir: URL) {
    let p = moreCut(dir, ["a", "b", "c", "d"]), u = p.cuts.map(\.uid)
    var s = ClipSelection.click(u[1], chosen: [], lead: nil, order: u, command: false, shift: false)
    expect("click chooses one", s.chosen, [u[1]])
    s = ClipSelection.click(u[3], chosen: s.chosen, lead: s.lead, order: u, command: false, shift: true)
    expect("shift takes the range", s.chosen, [u[1], u[2], u[3]]); expect("shift keeps the lead", s.lead, u[1])
    s = ClipSelection.click(u[2], chosen: s.chosen, lead: s.lead, order: u, command: true, shift: false)
    expect("command takes one away", s.chosen, [u[1], u[3]])
    s = ClipSelection.click(u[1], chosen: s.chosen, lead: s.lead, order: u, command: true, shift: false)
    expect("another leads when the lead goes", s.lead, u[3])
    expect("the list's new one leads", ClipSelection.lead(u[0], was: [u[0]], now: [u[0], u[2]], order: u), u[2])

    p.picked = [u[0], u[2]]
    expect("several", p.chosen(u[0]), [u[0], u[2]])
    expect("outside them, it alone", p.chosen(u[1]), [u[1]])

    p.duplicate(p.chosen(u[0]))
    expect("duplicate all", p.cuts.map(\.id), ["a", "a-2", "b", "c", "c-2", "d"])
    p.setSpeed([u[0], u[2]], 2)
    expect("speed for all", p.cuts.filter { $0.speed == 2 }.map(\.id), ["a", "c"])
    p.mute([u[0], u[1]], true)
    expect("mute all", p.cuts.filter { $0.volume == 0 }.map(\.id), ["a", "b"])
    p.mute([u[0], u[1]], false)
    expect("unmute leaves no key", p.cuts.contains { $0.raw["volume"] != nil }, false)

    let board = NSPasteboard(name: NSPasteboard.Name("dc-more-\(UUID().uuidString)"))
    p.copy([u[0], u[2]], to: board)
    expect("paste several", p.paste(after: u[3], from: board), true)
    expect("pasted in order", p.cuts.map(\.id).suffix(3).map { $0 }, ["d", "a-3", "c-3"])
    p.remove([u[0], u[1], u[2]])
    expect("delete all", p.cuts.map(\.id), ["a-2", "c-2", "d", "a-3", "c-3"])
    board.releaseGlobally()
}

@MainActor private func moreInsert(_ dir: URL) {
    let p = moreCut(dir, ["a", "b"])
    p.insertPart("x.mp4", from: 1, to: 2.5, at: 2)
    expect("splits around it", p.cuts.map(\.id), ["a", "x", "a-b", "b"])
    expect("in and out", p.cuts.map { [$0.inS, $0.outS] }, [[0, 2], [1, 2.5], [2, 4], [0, 4]])
    p.insertPart("x.mp4", from: 0, to: 1, at: 4 + 1.5)
    expect("at a boundary nothing is split", p.cuts.map(\.id), ["a", "x", "a-b", "x-2", "b"])
    p.insertPart("y.mp4", from: 0, to: 1, at: 99)
    expect("behind the end", p.cuts.last?.id, "y")
    p.insertPart("z.mp4", from: 0, to: 1, after: p.cuts[0].uid)
    expect("behind a clip", p.cuts[1].id, "z")

    // A part of the same file put into a clip does not take that clip's marker.
    let q = moreCut(dir, ["a"])
    q.addMarker(at: 3)
    q.insertPart("a.mp4", from: 2.5, to: 3.5, at: 2)
    expect("marker stays with what it lay over", q.markers.map(\.at), [4])
}

@MainActor private func moreCompare(_ dir: URL) {
    let at = dir.appendingPathComponent("project/artifacts"), renders = dir.appendingPathComponent("project/renders")
    try! FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: renders, withIntermediateDirectories: true)
    for (u, age) in [(at.appendingPathComponent("a.mp4"), 0.0), (at.appendingPathComponent("old.mov"), -100), (renders.appendingPathComponent("final.mp4"), -10), (renders.appendingPathComponent("notes.txt"), 0)] {
        FileManager.default.createFile(atPath: u.path, contents: Data())
        try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(age)], ofItemAtPath: u.path)
    }
    let json = at.appendingPathComponent("edit_decisions.json")
    try! VideoProject.write(["cuts": [["id": "a", "source": "a.mp4", "in_seconds": 0.0, "out_seconds": 1.0]]], to: json)
    expect("renders, newest first, without the clips", VideoProject(path: json.path).renders().map(\.lastPathComponent), ["final.mp4", "old.mov"])
    expect("standing still it follows the picture", VideoProject.apart(1, 1.05, rate: 0), true)
    expect("playing a little off is fine", VideoProject.apart(1, 1.05, rate: 1), false)
}

@MainActor private func moreSchedule() {
    let name = "dc-more-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 12 * 3600)
    expect("tonight", ScheduledExports.tonight(noon, calendar), Date(timeIntervalSince1970: 22 * 3600))
    expect("after 22:00 it is the next day", ScheduledExports.tonight(Date(timeIntervalSince1970: 23 * 3600), calendar), Date(timeIntervalSince1970: 46 * 3600))

    let now = Date()
    let first = ScheduledExports(defaults: defaults)
    defer { for j in first.waiting { first.cancel(j.id) } }   // its own timer must not run them
    for (out, at) in [("late.mp4", -3600.0), ("due.mp4", -5), ("later.mp4", 3600)] {
        first.add(ScheduledExport(cut: "/nowhere/cut.json", out: "/nowhere/" + out, quality: "best", at: now.addingTimeInterval(at)))
    }
    let s = ScheduledExports(defaults: defaults)
    expect("remembered", s.waiting.count, 3)
    var ran: [String] = []
    s.run = { ran.append(URL(fileURLWithPath: $0.out).lastPathComponent) }
    s.tick(now)
    expect("the due one runs", ran, ["due.mp4"])
    expect("the later one waits", s.waiting.map(\.out), ["/nowhere/later.mp4"])
    expect("the missed one is said", s.reports.count == 1 && s.reports[0].contains("late.mp4"), true)
    s.cancel(s.waiting[0].id); s.dismiss(0)
    let after = ScheduledExports(defaults: defaults)
    expect("cancel and dismiss are kept", [after.waiting.count, after.reports.count], [0, 0])
}
