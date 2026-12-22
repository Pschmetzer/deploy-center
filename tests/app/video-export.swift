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
    expect("export: sound only", await scored.writeSound(to: out("s.m4a")), ExportEnd.done)
    let kinds = try? await AVURLAsset(url: out("s.m4a")).load(.tracks).map(\.mediaType)
    expect("export: with nothing but sound", kinds ?? [], [.audio])
    expect("export: a cut without sound says so", await silent.writeSound(to: out("n.m4a")), ExportEnd.failed(L("This cut has no sound.", "Dieser Schnitt hat keinen Ton.")))
    expect("export: the picture", await silent.writePicture(to: out("p.png"), at: 9), ExportEnd.done)
    expect("export: as large as the frame", size(out("p.png")), CGSize(width: 1080, height: 1920))
    expect("export: a GIF", await silent.writeGIF(to: out("g.gif")), ExportEnd.done)
    expect("export: ten pictures a second", count(out("g.gif")), 10)
    expect("export: a small GIF", size(out("g.gif")), CGSize(width: 270, height: 480))
    var r = CutRange()
    r.mark(3, start: true); r.mark(2, start: false)
    expect("export: an end before the start takes the start away", [r.start, r.end], [nil, 2.0])
    expect("export: a range within the cut", r.span(1.5), 0...1.5)
    r.mark(5, start: true)
    expect("export: nothing left of it", r.span(4) == nil, true)
    silent.range.start = 0.5
    expect("export: a GIF of the range", await silent.writeGIF(to: out("r.gif")), ExportEnd.done)
    expect("export: half as long", count(out("r.gif")), 5)
    expect("export: a video of the range", await silent.write(to: out("r.mp4"), .small), ExportEnd.done)
    let long = (try? await AVURLAsset(url: out("r.mp4")).load(.duration).seconds) ?? 0
    expect("export: as long as the range", (long * 10).rounded(), 5.0)
    expect("export: Shorts take three minutes", [VideoPlace.shorts.note(180) == nil, VideoPlace.shorts.note(181) == nil], [true, false])
    expect("export: no limit is made up", VideoPlace.tiktok.note(9999) == nil, true)
    expect("export: a GIF has a longest length", GIFPlan.times(GIFPlan.longest + 1) == nil, true)
}
