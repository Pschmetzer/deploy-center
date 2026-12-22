import AVFoundation
import Foundation

@MainActor func suite_video_review() {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("dc review ü \(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    func put(_ name: String) -> String {
        let u = dir.appendingPathComponent(name)
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: u)
        return u.path
    }
    func project(_ doc: [String: Any], in folder: URL) -> VideoProject {
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = folder.appendingPathComponent("edit_decisions.json")
        try? VideoProject.write(doc, to: json)
        return VideoProject(path: json.path)
    }

    // Covered areas, cards and pictures go along when files are collected or found again.
    do {
        let clip = put("cut/Über uns.mov"), back = put("cut/back ground.png")
        _ = put("cut/cards/card-1.png"); _ = put("cut/cards/shot.png")
        let area = CoverArea(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), what: "key").written
        let p = project(["version": "1.0",
                         "cuts": [["id": "a", "source": clip, "in_seconds": 0.0, "out_seconds": 2.0],
                                  ["id": "card", "source": "cards/card-1.png", "in_seconds": 0.0, "out_seconds": 3.0]],
                         "metadata": ["covers": [clip: [area]], "cards": ["cards/card-1.png": ["kind": "shot", "picture": "cards/shot.png"]],
                                      "look": ["a": ["background": ["picture": back]]]]], in: dir.appendingPathComponent("cut"))
        expectSame("pictures behind people and on cards are used", VideoProject.unused(p.whole, at: p.url).map(\.lastPathComponent), [])

        let to = dir.appendingPathComponent("gesammelt ö")
        expectSame("collect finds everything", (try? VideoProject.collect(p.whole, at: p.url, into: to)) ?? ["?"], [])
        let c = VideoProject(path: to.appendingPathComponent("edit_decisions.json").path)
        expectSame("the collected copy is still covered", c.covers(of: to.appendingPathComponent("media/Über uns.mov")).count, 1)
        expectSame("the collected card can be edited, its picture is there", c.card(c.cuts.last?.uid)?.picture ?? "", "media/shot.png")
        expectSame("the backdrop picture is collected", c.cuts.first?.backdrop == .picture("media/back ground.png"), true)
        expectSame("as a file", fm.fileExists(atPath: to.appendingPathComponent("media/back ground.png").path), true)

        // Moved away and found again.
        let moved = dir.appendingPathComponent("moved/Über uns.mov")
        try? fm.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.moveItem(atPath: clip, toPath: moved.path)
        p.relink(to: VideoProject.files(below: moved.deletingLastPathComponent()))
        expectSame("a file that was found again is still covered", p.covers(of: moved).count, 1)
    }
}
