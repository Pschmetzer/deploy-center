import AVFoundation
import ImageIO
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

    // Every trim of a clip takes from one cleaned copy of its source.
    do {
        let tone = dir.appendingPathComponent("tön.caf")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        do {
            let file = try? AVAudioFile(forWriting: tone, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000)!
            buffer.frameLength = 96_000
            for c in 0..<2 { for i in 0..<96_000 { buffer.floatChannelData![c][i] = sinf(Float(i) * 0.05) * 0.3 } }
            try? file?.write(from: buffer)
        }
        let p = VideoProject(path: "")
        func range(_ from: Double, _ long: Double) -> CMTimeRange { CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(seconds: long, preferredTimescale: 600)) }
        var first: (file: URL, part: CMTimeRange)?, second: (file: URL, part: CMTimeRange)?, done = false
        Task { @MainActor in
            first = await p.clipSound(tone, range(0, 1), clean: true)
            second = await p.clipSound(tone, range(0.5, 1), clean: true)
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        if p.note.isEmpty {   // a Mac without the isolation unit says so
            expectSame("a trim does not clean the source again", second?.file, first?.file)
            expectSame("and takes its own part of the copy", second?.part.start.seconds, 0.5)
        }
    }

    // A slider moved with the arrow keys is never "held": the change is kept at once, as one step to undo.
    do {
        var s = Sliding()
        expectSame("a key press is kept", s.set(0.4), 0.4)
        expectSame("taking the slider keeps nothing", s.hold(true), nil)
        expectSame("a drag waits", s.set(0.6), nil)
        expectSame("and shows where it is", s.value, 0.6)
        expectSame("until it is let go", s.hold(false), 0.6)

        let p = project(["version": "1.0", "cuts": [[String: Any]](), "audio": ["music": ["asset_id": "m.mp3", "volume": 1.0]]], in: dir.appendingPathComponent("music"))
        let undo = UndoManager()
        undo.groupsByEvent = false; p.undo = undo
        undo.beginUndoGrouping(); p.slideMusic(0.5, held: false); undo.endUndoGrouping()
        expectSame("the volume by keyboard is unsaved", p.dirty, true)
        undo.undo()
        expectSame("and can be undone", p.musicVolume, 1)
        p.slideMusic(0.3, held: true)
        expectSame("a drag makes no step on its way", p.dirty, false)
    }

    // A new cut from many files can be stopped, and then nothing is written.
    do {
        let to = dir.appendingPathComponent("neu.json"), job = AddJob()
        let files = (0..<5).map { dir.appendingPathComponent("b\($0).png") }
        var written: Bool?, said = "", done = false
        Task { @MainActor in
            let stop = Task { @MainActor in while job.progress == nil { await Task.yield() }; job.cancel() }
            written = try? await VideoProject.writeNew(files, nil, to: to, job: job)
            await stop.value
            expectSame("stopped: no cut", written, false)
            expectSame("and no file", fm.fileExists(atPath: to.path), false)
            do { _ = try await VideoProject.writeNew([dir.appendingPathComponent("no.mov")], nil, to: to, job: job) } catch { said = error.localizedDescription }
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        expectSame("no empty cut from files that cannot be read", said, L("None of these files can be read.", "Keine dieser Dateien ist lesbar."))
    }

    // Cutting stretches out: narration moves once, and the pieces are not each faded like the whole clip.
    do {
        let p = project(["version": "1.0",
                         "cuts": [["id": "a", "source": "a.mov", "in_seconds": 0.0, "out_seconds": 10.0, "transition_in": "fade", "transition_out": "crossfade",
                                   "fade_in_seconds": 1.0, "fade_out_seconds": 2.0],
                                  ["id": "b", "source": "b.mov", "in_seconds": 0.0, "out_seconds": 10.0]],
                         "audio": ["narration": ["segments": [["asset_id": "n.mp3", "start_seconds": 12.0, "end_seconds": 14.0]]]]], in: dir.appendingPathComponent("tidy"))
        p.cutOut([SpeechSpan(start: 1, end: 3), SpeechSpan(start: 5, end: 6)])
        let said = ((p.doc["audio"] as? [String: Any])?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? []
        expectSame("the narration moves up by what went, once", said.first?["start_seconds"] as? Double, 9)
        expectSame("and is as long as before", said.first?["end_seconds"] as? Double, 11)
        let parts = p.cuts.prefix(3).map(\.raw)
        expectSame("one transition in, at the front", parts.map { $0["transition_in"] as? String ?? "-" }, ["fade", "-", "-"])
        expectSame("one out, at the back", parts.map { $0["transition_out"] as? String ?? "-" }, ["-", "-", "crossfade"])
        expectSame("the sound fades in once", parts.map { $0["fade_in_seconds"] as? Double ?? 0 }, [1, 0, 0])
        expectSame("and out once", parts.map { $0["fade_out_seconds"] as? Double ?? 0 }, [0, 0, 2])
    }

    // Every picture the clip picker offers is a still, not a video that cannot be read.
    do {
        let names = ["a.PNG", "b.tif", "c.heif", "d.bmp", "e.gif", "f.jpeg", "g.mov", "h.mp4", "i.svg", "j"]
        expectSame("pictures are stills", names.map { VideoProject.isStill(URL(fileURLWithPath: "/x/\($0)")) }, [true, true, true, true, true, true, false, false, false, false])
    }

    // Split at scene changes: the sound does not fade at every new piece.
    do {
        let p = project(["version": "1.0", "cuts": [["id": "a", "source": "a.mov", "in_seconds": 0.0, "out_seconds": 9.0, "fade_in_seconds": 1.0, "fade_out_seconds": 2.0]]],
                        in: dir.appendingPathComponent("scenes"))
        p.split(p.cuts[0].uid, atSource: [3, 6])
        expectSame("scene pieces fade in once", p.cuts.map { $0.raw["fade_in_seconds"] as? Double ?? 0 }, [1, 0, 0])
        expectSame("and out once", p.cuts.map { $0.raw["fade_out_seconds"] as? Double ?? 0 }, [0, 0, 2])
    }

    // An export never writes over a picture the cut uses behind people.
    do {
        let back = put("export/hinten.png")
        let p = project(["version": "1.0", "cuts": [["id": "a", "source": "a.mov", "in_seconds": 0.0, "out_seconds": 2.0]],
                         "metadata": ["look": ["a": ["background": ["picture": back]]]]], in: dir.appendingPathComponent("export"))
        p.start(.picture, [(URL(fileURLWithPath: back), nil)], at: 0)
        expectSame("the backdrop picture is not written over", p.note, L("hinten.png is part of this cut. Pick another name.", "hinten.png gehört zu diesem Schnitt. Bitte einen anderen Namen wählen."))
        p.exportTask?.cancel()
    }

    // A long cut with other speeds: the picture does not run ahead of the timeline.
    do {
        let png = dir.appendingPathComponent("drift.png")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let out = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, ctx.makeImage()!, nil); CGImageDestinationFinalize(out)
        var done = false
        Task { @MainActor in
            let movie = await VideoProject.stillMovie(png)!.path
            let cuts = (0..<61).map { ["id": "c\($0)", "source": movie, "in_seconds": 0.0, "out_seconds": 1.0, "speed": [0.7, 1.5, 1.0][$0 % 3]] as [String: Any] }
            let p = project(["version": "1.0", "cuts": cuts], in: dir.appendingPathComponent("drift"))
            await p.rebuild()
            expectSame("the preview is as long as the timeline", abs((p.built?.0.duration.seconds ?? 0) - p.total) < 1.0 / 500, true)
            let video = p.built?.0.tracks(withMediaType: .video).first
            expectSame("without gaps between the clips", video?.segments.filter(\.isEmpty).count, 0)
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
