// The video editor's further tools (app/VideoMore*.swift): choosing several clips, the source preview, comparing,
// scheduled exports and the background behind a person.
import AppKit
import AVFoundation

@MainActor func suite_video_more() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-more-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    moreSelection(dir)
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
