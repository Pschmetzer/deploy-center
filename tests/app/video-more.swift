// The video editor's further tools (app/VideoMore*.swift): choosing several clips, the source preview, comparing,
// scheduled exports and the background behind a person.
import AppKit
import AVFoundation
import CoreImage

@MainActor func suite_video_more() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-more-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    moreSelection(dir)
    moreInsert(dir)
    moreCompare(dir)
    moreSchedule()
    moreBackdrop(dir)
    var done = false
    Task { @MainActor in await moreBackdropDrawn(dir); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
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
    expectSame("click chooses one", s.chosen, [u[1]])
    s = ClipSelection.click(u[3], chosen: s.chosen, lead: s.lead, order: u, command: false, shift: true)
    expectSame("shift takes the range", s.chosen, [u[1], u[2], u[3]]); expectSame("shift keeps the lead", s.lead, u[1])
    s = ClipSelection.click(u[2], chosen: s.chosen, lead: s.lead, order: u, command: true, shift: false)
    expectSame("command takes one away", s.chosen, [u[1], u[3]])
    s = ClipSelection.click(u[1], chosen: s.chosen, lead: s.lead, order: u, command: true, shift: false)
    expectSame("another leads when the lead goes", s.lead, u[3])
    expectSame("the list's new one leads", ClipSelection.lead(u[0], was: [u[0]], now: [u[0], u[2]], order: u), u[2])

    p.picked = [u[0], u[2]]
    expectSame("several", p.chosen(u[0]), [u[0], u[2]])
    expectSame("outside them, it alone", p.chosen(u[1]), [u[1]])

    p.duplicate(p.chosen(u[0]))
    expectSame("duplicate all", p.cuts.map(\.id), ["a", "a-2", "b", "c", "c-2", "d"])
    p.setSpeed([u[0], u[2]], 2)
    expectSame("speed for all", p.cuts.filter { $0.speed == 2 }.map(\.id), ["a", "c"])
    p.mute([u[0], u[1]], true)
    expectSame("mute all", p.cuts.filter { $0.volume == 0 }.map(\.id), ["a", "b"])
    p.mute([u[0], u[1]], false)
    expectSame("unmute leaves no key", p.cuts.contains { $0.raw["volume"] != nil }, false)

    let board = NSPasteboard(name: NSPasteboard.Name("dc-more-\(UUID().uuidString)"))
    p.copy([u[0], u[2]], to: board)
    expectSame("paste several", p.paste(after: u[3], from: board), true)
    expectSame("pasted in order", p.cuts.map(\.id).suffix(3).map { $0 }, ["d", "a-3", "c-3"])
    p.remove([u[0], u[1], u[2]])
    expectSame("delete all", p.cuts.map(\.id), ["a-2", "c-2", "d", "a-3", "c-3"])
    board.releaseGlobally()
}

@MainActor private func moreInsert(_ dir: URL) {
    let p = moreCut(dir, ["a", "b"])
    p.insertPart("x.mp4", from: 1, to: 2.5, at: 2)
    expectSame("splits around it", p.cuts.map(\.id), ["a", "x", "a-b", "b"])
    expectSame("in and out", p.cuts.map { [$0.inS, $0.outS] }, [[0, 2], [1, 2.5], [2, 4], [0, 4]])
    p.insertPart("x.mp4", from: 0, to: 1, at: 4 + 1.5)
    expectSame("at a boundary nothing is split", p.cuts.map(\.id), ["a", "x", "a-b", "x-2", "b"])
    p.insertPart("y.mp4", from: 0, to: 1, at: 99)
    expectSame("behind the end", p.cuts.last?.id, "y")
    p.insertPart("z.mp4", from: 0, to: 1, after: p.cuts[0].uid)
    expectSame("behind a clip", p.cuts[1].id, "z")

    // A part of the same file put into a clip does not take that clip's marker.
    let q = moreCut(dir, ["a"])
    q.addMarker(at: 3)
    q.insertPart("a.mp4", from: 2.5, to: 3.5, at: 2)
    expectSame("marker stays with what it lay over", q.markers.map(\.at), [4])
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
    expectSame("renders, newest first, without the clips", VideoProject(path: json.path).renders().map(\.lastPathComponent), ["final.mp4", "old.mov"])
    expectSame("standing still it follows the picture", VideoProject.apart(1, 1.05, rate: 0), true)
    expectSame("playing a little off is fine", VideoProject.apart(1, 1.05, rate: 1), false)
}

@MainActor private func moreSchedule() {
    let name = testSuite("dc-more"), defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 12 * 3600)
    expectSame("tonight", ScheduledExports.tonight(noon, calendar), Date(timeIntervalSince1970: 22 * 3600))
    expectSame("after 22:00 it is the next day", ScheduledExports.tonight(Date(timeIntervalSince1970: 23 * 3600), calendar), Date(timeIntervalSince1970: 46 * 3600))

    let now = Date()
    let first = ScheduledExports(defaults: defaults)
    defer { for j in first.waiting { first.cancel(j.id) } }   // its own timer must not run them
    for (out, at) in [("late.mp4", -3600.0), ("due.mp4", -5), ("later.mp4", 3600)] {
        first.add(ScheduledExport(cut: "/nowhere/cut.json", out: "/nowhere/" + out, quality: "best", at: now.addingTimeInterval(at)))
    }
    let s = ScheduledExports(defaults: defaults)
    expectSame("remembered", s.waiting.count, 3)
    var ran: [String] = []
    s.run = { ran.append(URL(fileURLWithPath: $0.out).lastPathComponent) }
    s.tick(now)
    expectSame("the due one runs", ran, ["due.mp4"])
    expectSame("the later one waits", s.waiting.map(\.out), ["/nowhere/later.mp4"])
    expectSame("the missed one is said", s.reports.count == 1 && s.reports[0].contains("late.mp4"), true)
    expectSame("the missed one is offered for now", s.missed.map(\.out), ["/nowhere/late.mp4"])
    s.exportNow(s.missed[0].id)
    expectSame("exporting it now runs it once and clears it", "\(ran.last ?? "") \(s.missed.count)", "late.mp4 0")
    expectSame("planned counts the waiting", s.planned, 1)
    s.cancel(s.waiting[0].id); s.dismiss(0)
    let after = ScheduledExports(defaults: defaults)
    expectSame("cancel and dismiss are kept", [after.waiting.count, after.reports.count], [0, 0])
}

@MainActor private func moreBackdrop(_ dir: URL) {
    expectSame("hex colour", Backdrop.rgb("#ff8000").map { [$0.0, ($0.1 * 255).rounded(), $0.2] }, [1, 128, 0])
    expectSame("no colour", [Backdrop.rgb("#ff80") == nil, Backdrop.rgb("+ff800") == nil, Backdrop(["color": "green"]) == nil], [true, true, true])
    expectSame("portrait video stands up", LookBackdrop.upright(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)), .right)
    expectSame("landscape stays", LookBackdrop.upright(.identity), .up)

    let p = moreCut(dir, ["a"]), uid = p.cuts[0].uid
    p.look(uid) { $0.backdrop = .colour("#00ff00") }
    expectSame("noted in metadata.look", ((p.whole["metadata"] as? [String: Any])?["look"] as? [String: Any])?.keys.sorted(), ["a"])
    expectSame("nothing new in the cut", (p.whole["cuts"] as? [[String: Any]])?.first?["look"] == nil, true)

    // A frame with nobody in it: all of it becomes the backdrop.
    let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
    let out = p.lookBackdrop(p.cuts[0], turn: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0))!.apply(red, colour: nil)
    expectSame("size and place stay", out.extent, red.extent)
    var pixel = [UInt8](repeating: 0, count: 4)
    CIContext(options: [.workingColorSpace: NSNull()]).render(out, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 160, y: 90, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    expectSame("nobody there, the colour shows", pixel.prefix(3).map { $0 > 128 }, [false, true, false])
}

/// Through the compositor and into a file.
@MainActor private func moreBackdropDrawn(_ dir: URL) async {
    let pic = dir.appendingPathComponent("red.png")
    let ctx = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor.red.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: pic)
    let json = dir.appendingPathComponent("drawn.json"), out = dir.appendingPathComponent("drawn.png")
    try! VideoProject.write(["cuts": [["id": "a", "source": pic.path, "in_seconds": 0.0, "out_seconds": 1.0]]], to: json)
    let p = VideoProject(path: json.path)
    p.look(p.cuts[0].uid) { $0.backdrop = .colour("#0000ff") }
    await p.rebuild()
    expectSame("picture written", await p.writePicture(to: out, at: 0.5), .done)
    let c = NSBitmapImageRep(data: (try? Data(contentsOf: out)) ?? Data())?.colorAt(x: 160, y: 90)?.usingColorSpace(.deviceRGB)
    expectSame("the backdrop is drawn", c.map { [$0.redComponent > 0.5, $0.blueComponent > 0.5] }, [false, true])
}
