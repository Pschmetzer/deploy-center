// The video editor's cuts (app/VideoEditor.swift): split, trim, undo, stills, and a save that keeps every other field.
import AppKit
import AVFoundation

/// The entry point is not async: the main run loop turns until the checks are through.
@MainActor func suite_video_editor() {
    var done = false
    Task { @MainActor in await videoEditorChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor private func videoEditorChecks() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    // A picture as the only source: no movie is needed in the repo.
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let png = dir.appendingPathComponent("a.png")
    try! rep.representation(using: .png, properties: [:])!.write(to: png)

    let file = dir.appendingPathComponent("edit_decisions.json")
    try! Data(#"{"version":"1.0","render_runtime":"ffmpeg","keep":{"x":1},"cuts":[{"id":"a","source":"a.png","in_seconds":0,"out_seconds":4,"speed":2,"reason":"why"},{"id":"gone","source":"no.mp4","in_seconds":1,"out_seconds":2}],"audio":{"music":{"asset_id":"m.mp3","volume":0.5}}}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false
    p.undo = undo
    func step(_ f: () -> Void) { undo.beginUndoGrouping(); f(); undo.endUndoGrouping() }

    expect("video: length with speed", p.total, 3.0)
    step { p.split(at: 0.5) }
    expect("video: split at the playhead", p.cuts.map(\.id), ["a", "a-b", "gone"])
    expect("video: split in source seconds", p.cuts[0].outS, 1.0)
    expect("video: both halves have a uid of their own", Set(p.cuts.map(\.uid)).count, 3)
    undo.undo()
    expect("video: undo", p.cuts.map(\.id), ["a", "gone"])
    undo.redo()
    expect("video: redo", p.cuts.count, 3)
    undo.undo()
    step { p.trim(at: 1, start: true) }
    expect("video: start here", p.cuts[0].inS, 2.0)
    step { p.duplicate(p.cuts[0].uid) }
    expect("video: a copy gets a free id", p.cuts.map(\.id), ["a", "a-2", "gone"])
    let new = await VideoProject.newCuts([png], taken: ["a"])
    expect("video: a picture lasts three seconds", new.map(\.outS), [3.0])
    expect("video: a new clip gets a free id", new.map(\.id), ["a-2"])
    // The timeline: trimming by its edges and moving, both one step to undo. The first cut runs at speed 2 from 2 to 4 s.
    step { p.trim(p.cuts[0].uid, start: false, by: -0.5) }
    expect("video: an edge moves in timeline seconds", p.cuts[0].outS, 3.0)
    undo.undo()
    step { p.trim(p.cuts[0].uid, start: true, by: 9) }
    expect("video: a clip keeps a moment", p.cuts[0].inS, 3.95)
    undo.undo()
    step { p.trim(p.cuts[0].uid, start: true, by: -9) }
    expect("video: no clip starts before its file", p.cuts[0].inS, 0.0)
    undo.undo()
    step { p.move(p.cuts[0].uid, to: 2) }
    expect("video: a clip moves to the end", p.cuts.map(\.id), ["a-2", "gone", "a"])
    step { p.move(p.cuts[2].uid, to: 0) }
    expect("video: and to the start", p.cuts.map(\.id), ["a", "a-2", "gone"])
    undo.undo(); undo.undo()
    expect("video: a clip lands behind the one whose middle it passed", TimelineMath.slot(2.0, others: [(start: 0, length: 2), (start: 2, length: 2)]), 1)
    expect("video: behind all others", TimelineMath.slot(9, others: [(start: 0, length: 2), (start: 2, length: 2)]), 2)
    expect("video: a small drag of a long first clip keeps its place", TimelineMath.slot(5.5, others: [(start: 10, length: 2)]), 0)
    expect("video: the whole cut fits at zoom 1", TimelineMath.scale(total: 10, width: 800, zoom: 1), 80.0)
    expect("video: a long cut is never wider than can be drawn", TimelineMath.scale(total: 3600, width: 800, zoom: 20) * 3600 <= 16_000.5, true)
    expect("video: time with hundredths", TimelineMath.label(63.456, digits: 2), "1:03.46")
    step { p.resolution = "1080x1920" }

    await p.rebuild()
    expect("video: the preview starts at the beginning", p.playhead, 0.0)
    expect("video: a missing file is named", p.missing, ["no.mp4"])
    expect("video: a picture is on the timeline as long as its cut", ((p.player.currentItem?.asset.duration.seconds ?? 0) * 10).rounded(), 20.0)
    expect("video: the format is the frame", p.player.currentItem?.videoComposition?.renderSize ?? .zero, CGSize(width: 1080, height: 1920))

    // An out point behind the end of a one-second movie: what is there plays, it is not called missing.
    let movie = await VideoProject.stillMovie(png)!
    step { p.edit { p.cuts = [VideoCut(raw: ["id": "long", "source": movie.path, "in_seconds": 0.0, "out_seconds": 9.0])] } }
    await p.rebuild()
    expect("video: an out point behind the end is no missing file", p.missing, [])
    expect("video: the clip keeps its own length", ((p.player.currentItem?.asset.duration.seconds ?? 0) * 10).rounded(), 10.0)
    // Markers and narration go along with the clips; a clip can be set aside, copied and pasted.
    let set = dir.appendingPathComponent("set.json")
    try! Data(#"{"cuts":[{"id":"a","source":"a.png","in_seconds":0,"out_seconds":2},{"id":"b","source":"a.png","in_seconds":0,"out_seconds":2}],"audio":{"narration":{"segments":[{"asset_id":"n.wav","start_seconds":2.5,"end_seconds":3.5}]}}}"#.utf8).write(to: set)
    let q = VideoProject(path: set.path), back = UndoManager()
    back.groupsByEvent = false; q.undo = back
    func act(_ f: () -> Void) { back.beginUndoGrouping(); f(); back.endUndoGrouping() }
    func voice() -> [Double] {
        let s = ((q.doc["audio"] as? [String: Any])?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? []
        return s.flatMap { [($0["start_seconds"] as? NSNumber)?.doubleValue ?? -1, ($0["end_seconds"] as? NSNumber)?.doubleValue ?? -1] }
    }
    act { q.addMarker(at: 3) }
    act { q.trim(q.cuts[0].uid, start: false, by: -1) }
    expect("video: narration goes along with its clip", voice(), [1.5, 2.5])
    expect("video: and so does a marker", q.markers.map(\.at), [2.0])
    back.undo()
    expect("video: undo puts both back", voice() + q.markers.map(\.at), [2.5, 3.5, 3.0])
    act { q.move(q.cuts[1].uid, to: 0) }
    expect("video: moving the clip takes them with it", voice() + q.markers.map(\.at), [0.5, 1.5, 1.0])
    back.undo()
    act { q.split(at: 2.8) }
    expect("video: a split moves nothing", voice() + q.markers.map(\.at), [2.5, 3.5, 3.0])
    back.undo(); back.undo()
    expect("video: undone to what is saved, nothing to save", q.dirty, false)
    act { q.setAside(q.cuts[0].uid) }
    expect("video: set aside", q.cuts.map(\.id) + q.aside.compactMap { $0["id"] as? String }, ["b", "a"])
    act { q.bringBack(0, after: nil) }
    expect("video: and brought back", q.cuts.map(\.id), ["b", "a"])
    let board = NSPasteboard(name: .init("dc-video-test")); defer { board.releaseGlobally() }
    q.copy(q.cuts[0].uid, to: board)
    var pasted = false
    act { pasted = q.paste(after: q.cuts[0].uid, from: board) }
    expect("video: pasted with an id and a full path of its own", [q.cuts[1].id, q.cuts[1].source], ["b-2", png.path])
    expect("video: paste says so", pasted, true)
    expect("video: snap", [CutMath.snap(1.04, to: [0, 1, 2], within: 0.05), CutMath.snap(1.2, to: [0, 1, 2], within: 0.05)], [1.0, 1.2])

    // Music under it: half a second of silence, but a real file.
    let wav = dir.appendingPathComponent("m.wav"), pcm = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    do {
        let buf = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 22_050)!; buf.frameLength = 22_050
        try! AVAudioFile(forWriting: wav, settings: pcm.settings).write(from: buf)
    }
    let scored = dir.appendingPathComponent("scored.json")
    try! JSONSerialization.data(withJSONObject: ["cuts": [["id": "a", "source": movie.path, "in_seconds": 0, "out_seconds": 1]], "audio": ["music": ["asset_id": "m.wav"], "narration": ["segments": [["asset_id": "m.wav", "start_seconds": 0.2]]]]] as [String: Any]).write(to: scored)
    let m = VideoProject(path: scored.path)
    await m.rebuild()
    expect("video: narration and music are in the preview, no empty track", m.built?.0.tracks(withMediaType: .audio).map { !$0.segments.isEmpty } ?? [], [true, true])
    expect("video: export with music", await m.write(to: dir.appendingPathComponent("scored.mp4"), .small), ExportEnd.done)

    // The export, from that short movie.
    let mp4 = dir.appendingPathComponent("out.mp4")
    try! Data("old".utf8).write(to: mp4)
    let stopped = Task { @MainActor in await p.write(to: mp4, .best) }
    stopped.cancel()
    expect("video: a cancelled export is no failure", await stopped.value, ExportEnd.cancelled)
    expect("video: and leaves the old file", (try? String(contentsOf: mp4, encoding: .utf8)) ?? "", "old")
    expect("video: export", await p.write(to: mp4, .small), ExportEnd.done)
    let side = try? await AVURLAsset(url: mp4).loadTracks(withMediaType: .video).first?.load(.naturalSize)
    expect("video: 720p keeps the portrait frame", side ?? .zero, CGSize(width: 720, height: 1280))
    expect("video: no export runs any more", p.progress == nil, true)
    expect("video: a place that is not there fails", { if case .failed = $0 { true } else { false } }(await p.write(to: dir.appendingPathComponent("no/x.mp4"), .best)), true)
    expect("video: the time left", VideoProject.timeLeft(fraction: 0.25, elapsed: 4) ?? "", L("about 12 s left", "noch etwa 12 s"))
    expect("video: the time left in minutes", VideoProject.timeLeft(fraction: 0.1, elapsed: 20) ?? "", L("about 3 min left", "noch etwa 3 min"))
    expect("video: no guess from nothing", VideoProject.timeLeft(fraction: 0.01, elapsed: 9) == nil, true)
    undo.undo()

    p.musicVolume = 0.25
    p.save()
    let o = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    expect("video: other fields stay", (o["keep"] as? [String: Int]) ?? [:], ["x": 1])
    expect("video: the reason stays", (o["cuts"] as? [[String: Any]])?.first?["reason"] as? String ?? "", "why")
    expect("video: the volume is saved", ((o["audio"] as? [String: Any])?["music"] as? [String: Any])?["volume"] as? Double ?? 0, 0.25)
    expect("video: the first original is kept", FileManager.default.fileExists(atPath: file.path + ".bak"), true)

    let target = (o["metadata"] as? [String: Any])?["compose_target"] as? [String: Any]
    expect("video: the format reaches the renderer", "\(target?["width"] ?? 0)x\(target?["height"] ?? 0) \(target?["fit"] ?? "")", "1080x1920 cover")

    let broken = dir.appendingPathComponent("broken.json")
    try! Data("{ not json".utf8).write(to: broken)
    let b = VideoProject(path: broken.path)
    b.dirty = true; b.save()
    expect("video: a file that cannot be read is not written over", (try? String(contentsOf: broken, encoding: .utf8)) ?? "", "{ not json")
    await b.rebuild()
    expect("video: the preview does not wipe the message", b.note.contains("broken.json"), true)
    let other = dir.appendingPathComponent("package.json")
    try! Data(#"{"name":"x"}"#.utf8).write(to: other)
    expect("video: a JSON without cuts is not a cut", VideoProject(path: other.path).readable, false)
}
