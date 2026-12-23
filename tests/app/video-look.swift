// The look of the video editor's clips (app/VideoLook*.swift): the sums, the cut file, and pixels read back from an export.
import AppKit
import AVFoundation

@MainActor func suite_video_look() {
    var done = false
    Task { @MainActor in await videoLookChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

/// A picture of one or two colours, side by side.
@MainActor private func lookPicture(_ u: URL, _ w: Int, _ h: Int, _ left: NSColor, _ right: NSColor) {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(left.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
    ctx.setFillColor(right.cgColor); ctx.fill(CGRect(x: w / 2, y: 0, width: w - w / 2, height: h))
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: u)
}

/// The colour at a point of the frame (fractions from the top left), as three 0 or 1, 1 from about a third up (half of a cross-fade counts).
@MainActor private func lookPixel(_ movie: URL, at seconds: Double, _ x: Double, _ y: Double) async -> [Int] {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    guard let img = try? await g.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image,
          let c = NSBitmapImageRep(cgImage: img).colorAt(x: Int(x * Double(img.width - 1)), y: Int(y * Double(img.height - 1)))?.usingColorSpace(.deviceRGB) else { return [] }
    return [c.redComponent, c.greenComponent, c.blueComponent].map { $0 > 0.3 ? 1 : 0 }
}

@MainActor private func videoLookChecks() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-look-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1), blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
    lookPicture(dir.appendingPathComponent("wide.png"), 640, 320, red, blue)

    // Geometry: a 2:1 picture in a square frame.
    let box = CGSize(width: 200, height: 100), frame = CGSize(width: 100, height: 100)
    expectSame("look: fill covers the frame", LookMath.rect(box: box, frame: frame, Placement()), CGRect(x: -50, y: 0, width: 200, height: 100))
    expectSame("look: fit shows it whole", LookMath.rect(box: box, frame: frame, Placement(fit: true)), CGRect(x: 0, y: 25, width: 100, height: 50))
    expectSame("look: zoom and position", LookMath.rect(box: box, frame: frame, Placement(fit: true, zoom: 2, x: 0.5, y: -0.25)), CGRect(x: 0, y: -25, width: 200, height: 100))
    expectSame("look: the frame inside a wider view", LookMath.inside(frame, CGSize(width: 300, height: 100)), CGRect(x: 100, y: 0, width: 100, height: 100))
    expectSame("look: placement in words is read", Placement(["scale": 2, "position": "fit 0.5,-0.25"]), Placement(fit: true, zoom: 2, x: 0.5, y: -0.25))
    let words = Placement(["position": "center"])
    expectSame("look: an untouched word stays", words.written(into: ["position": "center", "animation": "static"])?["position"] as? String, "center")
    expectSame("look: nothing set leaves no transform", Placement().written(into: nil) == nil, true)

    let tik = SafeArea.tiktok.free(in: CGRect(x: 10, y: 20, width: 1000, height: 2000))
    expectSame("look: the safe area of TikTok", [tik.minX, tik.minY, tik.width, tik.height].map { Int($0.rounded()) }, [50, 160, 830, 1360])

    let file = dir.appendingPathComponent("edit_decisions.json")
    try! Data(#"{"version":"1.0","render_runtime":"ffmpeg","metadata":{"resolution":"320x320"},"cuts":[{"id":"w","source":"wide.png","in_seconds":0,"out_seconds":1}]}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), out = dir.appendingPathComponent("out.mp4")
    func export() async -> ExportEnd { await p.rebuild(); return await p.write(to: out, .best) }

    var end = await export()
    expectSame("look: export", end, .done)
    var left = await lookPixel(out, at: 0.5, 0.25, 0.1), right = await lookPixel(out, at: 0.5, 0.75, 0.1)
    expectSame("look: filled, both halves to the top", [left, right], [[1, 0, 0], [0, 0, 1]])
    p.look(p.cuts[0].uid) { $0.placement.fit = true }
    end = await export()
    left = await lookPixel(out, at: 0.5, 0.25, 0.1); right = await lookPixel(out, at: 0.5, 0.25, 0.5)
    expectSame("look: fitted, black above", [left, right], [[0, 0, 0], [1, 0, 0]])
    p.look(p.cuts[0].uid) { $0.placement.x = 0.5 }
    end = await export()
    left = await lookPixel(out, at: 0.5, 0.25, 0.5); right = await lookPixel(out, at: 0.5, 0.75, 0.5)
    expectSame("look: moved right by half a frame", [left, right], [[0, 0, 0], [1, 0, 0]])

    // Slow zoom: fitted the picture leaves the top black, at twice the size it covers it.
    p.look(p.cuts[0].uid) { $0.placement = Placement(fit: true); $0.ramp = (1, 2) }
    expectSame("look: a ramp is a motion OpenMontage knows", (p.cuts[0].raw["transform"] as? [String: Any])?["animation"] as? String, "zoom-in")
    end = await export()
    left = await lookPixel(out, at: 0.02, 0.25, 0.1); right = await lookPixel(out, at: 0.95, 0.25, 0.1)
    expectSame("look: the picture grows", [left, right], [[0, 0, 0], [1, 0, 0]])
    p.save()
    let kept = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
    expectSame("look: no new key in the cut", (kept["cuts"] as? [[String: Any]])?[0]["look"] == nil, true)
    expectSame("look: the end zoom is in metadata", (((kept["metadata"] as? [String: Any])?["look"] as? [String: Any])?["w"] as? [String: Any])?["zoom_end"] as? Double, 2.0)
    let again = VideoProject(path: file.path)
    expectSame("look: and comes back", again.cuts[0].ramp.to, 2.0)
    again.edit {}   // compares what would be written with what was read
    expectSame("look: reading changes nothing", again.dirty, false)
    var motion = VideoCut(raw: ["transform": ["animation": "ken-burns"]])
    expectSame("look: OpenMontage's motion plays", motion.ramp.to, 1.22)
    motion.ramp = (1, 1)
    expectSame("look: and can be stopped", motion.raw["transform"] == nil, true)

    // Transitions: which one counts at a boundary, and that the clips keep their times.
    func two(_ a: [String: Any], _ b: [String: Any], _ global: [[String: Any]] = []) -> [LookTransition?] {
        LookMath.transitions([VideoCut(raw: ["in_seconds": 0, "out_seconds": 2].merging(a) { $1 }), VideoCut(raw: ["in_seconds": 0, "out_seconds": 1].merging(b) { $1 })], global: global)
    }
    expectSame("look: the incoming clip's word counts", two(["transition_out": "fade"], ["transition_in": "dissolve", "transition_duration": 0.4]), [nil, LookTransition(kind: .cross, seconds: 0.4), nil])
    expectSame("look: else the outgoing one's", two(["transition_out": "fade"], [:])[1], LookTransition(kind: .black, seconds: 0.5))
    expectSame("look: else the list, snapped to the boundary, no longer than a clip", two([:], [:], [["type": "slide-left", "at_seconds": 1.8, "duration_seconds": 3]])[1], LookTransition(kind: .slide, seconds: 1))
    expectSame("look: a said cut beats the list", two([:], ["transition_in": "cut"], [["type": "fade", "at_seconds": 2, "duration_seconds": 1]])[1], nil)

    lookPicture(dir.appendingPathComponent("red.png"), 64, 64, red, red)
    lookPicture(dir.appendingPathComponent("blue.png"), 64, 64, blue, blue)
    try! Data(#"{"version":"1.0","metadata":{"resolution":"320x320"},"cuts":[{"id":"r","source":"red.png","in_seconds":0,"out_seconds":1},{"id":"b","source":"blue.png","in_seconds":0,"out_seconds":1}]}"#.utf8).write(to: file)
    let q = VideoProject(path: file.path), second = q.cuts[1].uid
    func mixed(_ kind: TransitionKind, _ times: [Double], _ x: Double = 0.5) async -> [[Int]] {
        q.setTransition(second, out: false, kind, seconds: 0.8)
        await q.rebuild()
        let end = await q.write(to: out, .best)
        expectSame("look: export with \(kind)", end, .done)
        let item = q.player.currentItem!
        let ok = (try? await item.videoComposition?.isValid(for: item.asset, timeRange: CMTimeRange(start: .zero, duration: item.asset.duration), validationDelegate: nil)) ?? false
        expectSame("look: the instructions of \(kind) tile the cut", ok, true)
        expectSame("look: \(kind) keeps the length", (item.asset.duration.seconds * 10).rounded(), 20)
        let written = (try? await AVURLAsset(url: out).load(.duration).seconds) ?? 0
        expectSame("look: and so does the export with \(kind)", (written * 10).rounded(), 20)
        var out_: [[Int]] = []
        for t in times { out_.append(await lookPixel(out, at: t, x, 0.5)) }
        return out_
    }
    var seen = await mixed(.cross, [0.3, 1.0, 1.7])
    expectSame("look: cross-fade", seen, [[1, 0, 0], [1, 0, 1], [0, 0, 1]])
    seen = await mixed(.black, [0.3, 1.0, 1.7])
    expectSame("look: through black", seen, [[1, 0, 0], [0, 0, 0], [0, 0, 1]])
    seen = await mixed(.slide, [1.0], 0.25)
    var other = await mixed(.slide, [1.0], 0.75)
    expectSame("look: slide, halfway", seen + other, [[1, 0, 0], [0, 0, 1]])
    q.setTransition(second, out: false, nil, seconds: 0)
    expectSame("look: a hard cut again", q.cuts[1].raw["transition_in"] == nil, true)

    // Overlays.
    let square = CGSize(width: 1000, height: 1000)
    expectSame("look: an overlay in pixels", LookMath.overlayRect(["x": 10, "y": 20, "width": 500], natural: CGSize(width: 2, height: 1), frame: square), CGRect(x: 10, y: 20, width: 500, height: 250))
    expectSame("look: or in parts of the frame", LookMath.overlayRect(["x": 0.5, "y": 0, "width": 0.5, "height": 0.25], natural: .zero, frame: square), CGRect(x: 500, y: 0, width: 500, height: 250))
    // Another format: a logo stays in its corner and inside the picture, pixels or parts.
    let portrait = CGSize(width: 1080, height: 1920), landscape = CGSize(width: 1920, height: 1080)
    let logo = LookMath.moved(["x": 840, "y": 1760, "width": 200, "height": 100], natural: .zero, from: portrait, to: landscape)
    expectSame("look: a logo bottom right stays bottom right", LookMath.overlayRect(logo, natural: .zero, frame: landscape), CGRect(x: 1642, y: 948, width: 200, height: 100))
    let back = LookMath.overlayRect(LookMath.moved(logo, natural: .zero, from: landscape, to: portrait), natural: .zero, frame: portrait)
    expectSame("look: and comes back with its size", [back.width, back.height], [200, 100])
    let double = CGSize(width: 2000, height: 1000)
    let part = LookMath.moved(["x": 0.5, "y": 0.0, "width": 0.5, "height": 0.25], natural: .zero, from: square, to: double)
    expectSame("look: parts of the frame stay parts and keep the shape", LookMath.overlayRect(part, natural: .zero, frame: double), CGRect(x: 1500, y: 0, width: 500, height: 250))
    let over = LookMath.moved(["x": 0, "y": 0, "width": 1], natural: CGSize(width: 1, height: 2), from: landscape, to: portrait)
    expectSame("look: what outgrows the new frame is written in pixels", LookMath.overlayRect(over, natural: .zero, frame: portrait).width, 1920)
    let full = LookMath.overlayRect(LookMath.moved(["x": 0, "y": 0, "width": 1080, "height": 1920], natural: .zero, from: portrait, to: landscape), natural: .zero, frame: landscape)
    expectSame("look: a full-height overlay is made to fit", [full.height, full.minY], [1080, 0])
    try! Data(#"{"version":"1.0","metadata":{"resolution":"320x320"},"cuts":[{"id":"r","source":"red.png","in_seconds":0,"out_seconds":1},{"id":"r2","source":"red.png","in_seconds":0,"out_seconds":1},{"id":"b","source":"blue.png","in_seconds":0,"out_seconds":1,"layer":"overlay"}],"overlays":[{"asset_id":"b","start_seconds":1,"end_seconds":2,"position":{"x":160,"y":160,"width":160}}]}"#.utf8).write(to: file)
    let o = VideoProject(path: file.path)
    expectSame("look: an entry finds its cut", o.overlays.map { [$0.cut?.id ?? "", "\($0.start)", "\($0.length)"] }, [["b", "1.0", "1.0"]])
    expectSame("look: an overlay does not lengthen the cut", o.total, 2.0)
    await o.rebuild(); _ = await o.write(to: out, .best)
    let before = await lookPixel(out, at: 0.5, 0.75, 0.75), inside = await lookPixel(out, at: 1.5, 0.75, 0.75), beside = await lookPixel(out, at: 1.5, 0.25, 0.25)
    expectSame("look: the overlay at its time and place", [before, inside, beside], [[1, 0, 0], [0, 0, 1], [1, 0, 0]])
    func fits(_ p: VideoProject, _ height: CGFloat) -> Bool { p.overlays.first.map { CGRect(x: 0, y: 0, width: 320, height: height).contains(p.overlayBox($0)) } ?? false }
    let lower = o.copy(frame: "320x160")
    expectSame("look: a copy in a lower format keeps the overlay in the picture", fits(lower, 160), true)
    lower.resolution = "320x120"
    expectSame("look: so does choosing another format", fits(lower, 120), true)
    o.remove(o.cuts[0].uid)
    expectSame("look: an overlay moves with the clips", o.overlays[0].start, 0.0)
    o.showAsOverlay(o.cuts[0].uid)
    expectSame("look: the last clip of the main track stays", [o.overlays.count, o.cuts.filter(\.primary).count], [1, 1])
    o.backToMain(o.cuts[1].uid)
    o.showAsOverlay(o.cuts[1].uid)
    expectSame("look: a clip shown over the video", [o.overlays.count, o.cuts.filter(\.primary).count], [1, 1])
    o.backToMain(o.cuts[1].uid)
    expectSame("look: and back", [o.overlays.count, o.cuts.filter(\.primary).count], [0, 2])
    o.showAsOverlay(o.cuts[1].uid)
    o.remove(o.cuts[1].uid)
    expectSame("look: a deleted overlay leaves no entry", o.overlays.count, 0)

    // Following a face: a wide picture in an upright frame.
    let wide = CGSize(width: 1920, height: 1080), tall = CGSize(width: 1080, height: 1920)
    let keys = LookMath.follow([(0, nil), (0.5, CGPoint(x: 0.5, y: 0.5)), (1, nil)], box: wide, frame: tall, Placement())
    expectSame("look: a face in the middle moves nothing", keys, [[0, 0, 0], [0.5, 0, 0], [1, 0, 0]])
    let edge = LookMath.follow([(0, CGPoint(x: 0, y: 0.5))], box: wide, frame: tall, Placement())
    expectSame("look: at the edge the picture stops with its own", edge, [[0, 1.08, 0]])
    let step = LookMath.follow((0..<6).map { (Double($0), CGPoint(x: $0 < 3 ? 0.4 : 0.6, y: 0.5)) }, box: wide, frame: tall, Placement()).map { $0[1] }
    expectSame("look: a jump of the face is taken softly", zip(step, step.dropFirst()).allSatisfy { $0 >= $1 } && step[2] < step[0] && step[3] > step[5], true)
    expectSame("look: no face, no keys", LookMath.follow([(0, nil)], box: wide, frame: tall, Placement()), [])
    let mid = LookMath.position([[1, 0, 0], [2, 1, -1]], at: 1.5)
    expectSame("look: between two keys", [mid?.x ?? 9, mid?.y ?? 9], [0.5, -0.5])
    var f = VideoCut(raw: ["in_seconds": 1, "out_seconds": 2])
    f.setFace([[1, 0, 0], [2, 1, 0]])
    expectSame("look: the picture follows the keys", f.placement(at: 0.5).x, 0.5)
    // Keys looked for in portrait allow more than a landscape frame has: there the picture stays edge to edge.
    let shape = CGSize(width: 1920, height: 1080)
    expectSame("look: in a wider frame the followed picture shows no black", f.placement(at: 0.5, box: shape, frame: shape).x, 0.0)
    expectSame("look: in the frame it was looked for it moves as before", f.placement(at: 0.5, box: shape, frame: CGSize(width: 1080, height: 1920)).x, 0.5)
    f.follows = false
    expectSame("look: switched off it stays", [f.placement(at: 0.5).x, Double(f.faceKeys.count)], [0, 2])

    // Scene changes and the split at them.
    func grey(_ t: Double, _ v: UInt8) -> (second: Double, grey: [UInt8]) { (t, [v, v]) }
    expectSame("look: where the pictures jump, a second apart", LookMath.sceneChanges([grey(0, 0), grey(0.5, 5), grey(1, 200), grey(1.5, 0), grey(2.5, 200), grey(3, 200)]), [1, 2.5])
    try! Data(#"{"version":"1.0","cuts":[{"id":"long","source":"x.mp4","in_seconds":0,"out_seconds":9,"transition_in":"fade","transition_out":"slide"}]}"#.utf8).write(to: file)
    let s = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false; s.undo = undo
    undo.beginUndoGrouping(); s.split(s.cuts[0].uid, atSource: [6, 3, 9]); undo.endUndoGrouping()
    expectSame("look: pieces at the ticked changes", s.cuts.map { [$0.id, "\($0.inS)", "\($0.outS)"] }, [["long", "0.0", "3.0"], ["long-2", "3.0", "6.0"], ["long-3", "6.0", "9.0"]])
    expectSame("look: transitions stay at the outer ends", s.cuts.map { [$0.raw["transition_in"] as? String ?? "", $0.raw["transition_out"] as? String ?? ""] }, [["fade", ""], ["", ""], ["", "slide"]])
    undo.undo()
    expectSame("look: one step back", s.cuts.count, 1)

    var z = VideoCut(raw: ["in_seconds": 0, "out_seconds": 4]), z2 = z
    z.ramp = (1, 2); z2 = z; z.outS = 1; z2.inS = 1
    LookMath.parted(&z, &z2)
    expectSame("look: a split zoom goes on where it was", [z.ramp.from, z.ramp.to, z2.ramp.from, z2.ramp.to], [1, 1.25, 1.25, 2])
    // The sampling itself, on the movie of red and blue made above.
    q.setTransition(second, out: false, nil, seconds: 0)
    await q.rebuild(); _ = await q.write(to: out, .best)
    let jumps = LookMath.sceneChanges(await VideoProject.smallPictures(out, from: 0, to: 2))
    expectSame("look: the change of scene is found in a movie", jumps, [1])
    let faces = await VideoProject.faces(out, from: 0, to: 1)
    expectSame("look: no face in plain colour", [faces.count, faces.compactMap(\.face).count], [2, 0])

    // Colour: its own compositor, which also fades, and keeps what is see-through in a picture.
    let grey50 = NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
    lookPicture(dir.appendingPathComponent("grey.png"), 64, 64, grey50, grey50)
    lookPicture(dir.appendingPathComponent("half.png"), 64, 64, blue, NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0))
    try! Data(#"{"version":"1.0","metadata":{"resolution":"320x320"},"cuts":[{"id":"g","source":"grey.png","in_seconds":0,"out_seconds":1},{"id":"b","source":"red.png","in_seconds":0,"out_seconds":1,"transition_in":"fade","transition_duration":0.4}],"overlays":[{"asset_id":"half.png","start_seconds":0,"end_seconds":1,"position":{"x":0,"y":0,"width":1,"height":0.5}}]}"#.utf8).write(to: file)
    let c = VideoProject(path: file.path), grey = c.cuts[0].uid
    func colours() async -> [[Int]] {
        await c.rebuild()
        let end = await c.write(to: out, .best)
        expectSame("look: export with colour", end, .done)
        var seen: [[Int]] = []
        for (t, x, y) in [(0.5, 0.25, 0.25), (0.5, 0.75, 0.25), (0.5, 0.75, 0.75), (1.0, 0.5, 0.75), (1.5, 0.5, 0.75)] { seen.append(await lookPixel(out, at: t, x, y)) }
        return seen
    }
    c.look(grey) { $0.colour.brightness = 0.5 }
    var shades = await colours()
    expectSame("look: brighter, under a picture with a hole, then through black", shades, [[0, 0, 1], [1, 1, 1], [1, 1, 1], [0, 0, 0], [1, 0, 0]])
    c.look(grey) { $0.colour.brightness = -0.5 }
    shades = await colours()
    expectSame("look: darker", shades[2], [0, 0, 0])
    c.look(grey) { $0.colour = LookColour(); $0.colour.warmth = 1 }
    await c.rebuild()
    let item = c.player.currentItem!
    let g = AVAssetImageGenerator(asset: item.asset)
    g.videoComposition = item.videoComposition
    let img = try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
    let warm = img.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: $0.width / 2, y: $0.height * 3 / 4)?.usingColorSpace(.deviceRGB) }
    expectSame("look: warmer is more red than blue", (warm?.redComponent ?? 0) > (warm?.blueComponent ?? 1) + 0.05, true)
    expectSame("look: colour goes into metadata", c.cuts[0].colour.warmth, 1.0)
    c.look(grey) { $0.colour = LookColour() }
    expectSame("look: no colour, no entry", c.cuts[0].raw["look"] == nil, true)
}
