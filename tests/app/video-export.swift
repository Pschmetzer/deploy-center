// The video editor's exports (app/VideoExport*.swift), from the same kind of tiny movie the editor checks use.
import AppKit
import AVFoundation

@MainActor func suite_video_export() {
    var done = false
    Task { @MainActor in await videoExportChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor private func videoExportChecks() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-export-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    memset(rep.bitmapData!, 0, rep.bytesPerRow * 48)   // clear, not whatever was in memory
    let png = dir.appendingPathComponent("a.png")
    try! rep.representation(using: .png, properties: [:])!.write(to: png)
    let movie = await VideoProject.stillMovie(png)!
    let pcm = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    do {
        let buf = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 44_100)!; buf.frameLength = 44_100
        try! AVAudioFile(forWriting: dir.appendingPathComponent("m.wav"), settings: pcm.settings).write(from: buf)
    }
    /// A cut of the one-second movie, `doc` on top of it.
    func open(_ name: String, _ more: [String: Any] = [:]) async -> VideoProject {
        var doc: [String: Any] = ["cuts": [["id": "a", "source": movie.path, "in_seconds": 0, "out_seconds": 1]]]
        doc.merge(more) { $1 }
        let f = dir.appendingPathComponent(name)
        try! JSONSerialization.data(withJSONObject: doc).write(to: f)
        let p = VideoProject(path: f.path)
        await p.rebuild()
        return p
    }
    func out(_ name: String) -> URL { dir.appendingPathComponent(name) }
    func count(_ u: URL) -> Int { CGImageSourceCreateWithURL(u as CFURL, nil).map(CGImageSourceGetCount) ?? 0 }
    func size(_ u: URL) -> CGSize {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return .zero }
        return CGSize(width: i.width, height: i.height)
    }

    let silent = await open("silent.json", ["metadata": ["resolution": "1080x1920"]])
    let scored = await open("scored.json", ["audio": ["music": ["asset_id": "m.wav"]]])
    expectSame("export: sound only", await scored.writeSound(to: out("s.m4a")), ExportEnd.done)
    let kinds = try? await AVURLAsset(url: out("s.m4a")).load(.tracks).map(\.mediaType)
    expectSame("export: with nothing but sound", kinds == [AVMediaType.audio], true)
    expectSame("export: a cut without sound says so", await silent.writeSound(to: out("n.m4a")), ExportEnd.failed(L("This cut has no sound.", "Dieser Schnitt hat keinen Ton.")))
    expectSame("export: the picture", await silent.writePicture(to: out("p.png"), at: 9), ExportEnd.done)
    expectSame("export: as large as the frame", size(out("p.png")), CGSize(width: 1080, height: 1920))
    expectSame("export: a GIF", await silent.writeGIF(to: out("g.gif")), ExportEnd.done)
    expectSame("export: ten pictures a second", count(out("g.gif")), 10)
    expectSame("export: a small GIF", size(out("g.gif")), CGSize(width: 270, height: 480))
    let line: [String: Any] = ["id": "l", "source": movie.path, "in": 0.0, "out": 0.5, "text": "HELLO"]
    let worded = await open("worded.json", ["metadata": ["resolution": "320x320"], "subtitles": ["lines": [line]]])
    let bare = await open("bare.json", ["metadata": ["resolution": "320x320"], "subtitles": ["lines": [line], "burn": false]])
    for (p, name) in [(worded, "w"), (bare, "b")] {
        _ = await p.writePicture(to: out(name + ".png"), at: 0.2)
        _ = await p.writeGIF(to: out(name + ".gif"))
    }
    func bytes(_ name: String) -> Data { (try? Data(contentsOf: out(name))) ?? Data() }
    expectSame("export: a picture and a GIF carry the subtitle", [bytes("w.png") != bytes("b.png"), bytes("w.gif") != bytes("b.gif")], [true, true])
    var r = CutRange()
    r.mark(3, start: true); r.mark(2, start: false)
    expectSame("export: an end before the start takes the start away", [r.start, r.end], [nil, 2.0])
    expectSame("export: a range within the cut", r.span(1.5), 0...1.5)
    r.mark(5, start: true)
    expectSame("export: nothing left of it", r.span(4) == nil, true)
    // From the iPhone
    let phone = VideoPhone(), path = silent.url.path, id = VideoPhone.id(path), busy = ExportQueue.shared.busy
    var told: [String] = []
    ExportQueue.shared.busy = { false }
    phone.recent = { [path] }; phone.changed = { told.append(phone.cuts[0]["state"] ?? "-") }
    phone.drive = out("no-drive")
    phone.export(id)
    phone.drive = out("drive")
    try? FileManager.default.createDirectory(at: phone.drive, withIntermediateDirectories: true)
    await phone.export(id)?.value
    phone.export("0123456789abcdef")
    ExportQueue.shared.busy = busy
    expectSame("phone export: without iCloud Drive it fails, then it runs and is done", Array(told.prefix(3)), ["failed", "running", "done"])
    let landed = (try? FileManager.default.contentsOfDirectory(atPath: phone.drive.appendingPathComponent("Deploy Center").path)) ?? []
    expectSame("phone export: the video is in the folder, under the name the phone is told", landed, [phone.cuts[0]["note"] ?? ""])
    expectSame("phone export: the phone gets no path", phone.cuts[0].values.contains { $0.contains("/") }, false)
    expectSame("phone export: an unknown id exports nothing", phone.states["0123456789abcdef"]?.state, .failed)

    silent.range.start = 0.5
    expectSame("export: a GIF of the range", await silent.writeGIF(to: out("r.gif")), ExportEnd.done)
    expectSame("export: half as long", count(out("r.gif")), 5)
    expectSame("export: a video of the range", await silent.write(to: out("r.mp4"), .small), ExportEnd.done)
    let long = (try? await AVURLAsset(url: out("r.mp4")).load(.duration).seconds) ?? 0
    expectSame("export: as long as the range", (long * 10).rounded(), 5.0)
    // White text on a black picture: the brightest pixel says whether it is there.
    func brightest(_ u: URL, _ t: Double) async -> Int {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        guard let img = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { return -1 }
        let rep = NSBitmapImageRep(cgImage: img)
        var most: CGFloat = 0
        for x in 0..<img.width { for y in 0..<img.height { most = max(most, rep.colorAt(x: x, y: y)?.brightnessComponent ?? 0) } }
        return Int(most * 255)
    }
    let spoken = await open("spoken.json", ["subtitles": ["lines": [["source": movie.path, "text": "HELLO", "in": 0.7, "out": 1.0]]]])
    expectSame("export: with a subtitle", await spoken.write(to: out("t.mp4"), .small), ExportEnd.done)
    let lit = [await brightest(out("t.mp4"), 0.2), await brightest(out("t.mp4"), 0.85)]
    expectSame("export: the subtitle is there in its time", lit.map { $0 > 100 }, [false, true])
    let red = await open("red.json", ["metadata": ["look": ["a": ["color": ["saturation": 0.5]]]], "subtitles": spoken.subtitles])
    expectSame("export: a colour is drawn by the compositor", red.built?.1?.customVideoCompositorClass != nil, true)
    expectSame("export: with a colour and a subtitle", await red.write(to: out("c.mp4"), .small), ExportEnd.done)
    let drawn = await brightest(out("c.mp4"), 0.85)
    expectSame("export: the subtitle is there with a colour too", drawn > 100, true)
    spoken.range.start = 0.5
    expectSame("export: with a subtitle, a range", await spoken.write(to: out("u.mp4"), .small), ExportEnd.done)
    let part = [await brightest(out("u.mp4"), 0.05), await brightest(out("u.mp4"), 0.35)]
    expectSame("export: in a range the subtitle keeps its place", part.map { $0 > 100 }, [false, true])
    expectSame("export: the subtitle file counts from the range", SpeechText.within(spoken.shownSubtitles, spoken.exportSpan).map { [$0.start, $0.end].map { ($0 * 10).rounded() } }, [[2, 5]])
    var uneven = spoken.subtitleLines[0]
    uneven.words = [SpeechWord("One", uneven.inS, uneven.inS + 0.05), SpeechWord("more", uneven.inS + 0.05, uneven.outS)]; uneven.text = "One more"
    spoken.edit { spoken.subtitleLines = [uneven] }
    let untyped = spoken.wholeLine(spoken.shownSubtitles[0])
    spoken.setSubtitleText(spoken.shownSubtitles[0], "One more word", was: untyped)
    expectSame("subtitles: typed text is kept", spoken.subtitleLines[0].words.count, 3)
    spoken.setSubtitleText(spoken.shownSubtitles[0], "One more", was: untyped)
    expectSame("subtitles: the old text brings back the times of its words", NSDictionary(dictionary: spoken.subtitleLines[0].raw).isEqual(to: uneven.raw), true)
    expectSame("export: Shorts take three minutes", [VideoPlace.shorts.note(180) == nil, VideoPlace.shorts.note(181) == nil], [true, false])
    expectSame("export: no limit is made up", VideoPlace.tiktok.note(9999) == nil, true)
    _ = NSApplication.shared
    ExportQueue.shared.busy = { false }
    let files = CutShape.files(out("cut.mp4"), CutShape.allCases) { $0.lastPathComponent == "cut-16x9.mp4" }
    expectSame("export: a name that is taken gets a number", files.map(\.out.lastPathComponent), ["cut-9x16.mp4", "cut-16x9-2.mp4", "cut-1x1.mp4"])
    expectSame("export: one progress for several files", VideoProject.combined(0.5, done: 1, of: 3), 0.5)
    let before = (scored.version, scored.dirty, scored.resolution)
    scored.start(.video, files, at: 0, .small)
    await scored.exportTask?.value
    var sides: [CGSize] = []
    for f in files { sides.append((try? await AVURLAsset(url: f.out).loadTracks(withMediaType: .video).first?.load(.naturalSize)) ?? .zero) }
    expectSame("export: a file in each format", sides, [CGSize(width: 720, height: 1280), CGSize(width: 1280, height: 720), CGSize(width: 1080, height: 1080)])
    expectSame("export: every file can be shown and shared", scored.exported, files.map(\.out))
    expectSame("export: the open cut stays as it was", [scored.version == before.0, scored.dirty == before.1, scored.resolution == before.2, scored.progress == nil], [true, true, true, true])
    func rate(_ p: VideoProject) -> Int { Int(((p.built?.1?.frameDuration.seconds).map { 1 / $0 } ?? 0).rounded()) }
    silent.fps = 50
    await silent.rebuild()
    expectSame("export: the chosen frame rate", rate(silent), 50)
    expectSame("export: kept in metadata", (silent.doc["metadata"] as? [String: Any])?["fps"] as? Int ?? 0, 50)
    silent.fps = nil
    expectSame("export: like the first clip", [VideoProject.frameDuration([:], first: 29.97), VideoProject.frameDuration([:], first: 240), VideoProject.frameDuration([:], first: 0)].map { Int($0.value) * 30_000 / Int($0.timescale) }, [1001, 500, 1000])
    let queue = ExportQueue.shared
    var ran: [String] = [], free = false
    queue.busy = { !free }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    let one = queue.add("one") { c in ran.append(c ? "one cancelled" : "one"); await wait(0.1) }
    let two = queue.add("two") { c in ran.append(c ? "two cancelled" : "two") }
    let three = queue.add("three") { c in ran.append(c ? "three cancelled" : "three") }
    await wait(0.1)
    expectSame("export: nothing starts while the Mac is busy", [ran.isEmpty, queue.held], [true, true])
    two.cancel()
    await two.value
    free = true
    await one.value; await three.value
    expectSame("export: one after another, a cancelled one is told", ran, ["two cancelled", "one", "three"])
    expectSame("export: the queue is empty again", queue.jobs.count, 0)
    queue.busy = { false }
    expectSame("export: nothing runs, quitting asks nothing", queue.confirmQuit(), true)
    expectSame("export: a GIF has a longest length", GIFPlan.times(GIFPlan.longest + 1) == nil, true)
}
