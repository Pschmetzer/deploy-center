import AVFoundation
import CoreImage

@MainActor func suite_video_next() {
    let moved = SubtitleDrag.times(2, 3, .body, by: 1, from: 0, to: 10)
    expectSame("subtitle moved", [moved.start, moved.end], [3, 4])
    let stopped = SubtitleDrag.times(2, 3, .body, by: -5, from: 1, to: 10)
    expectSame("subtitle stays in its clip", [stopped.start, stopped.end], [1, 2])
    let start = SubtitleDrag.times(2, 3, .start, by: 5, from: 0, to: 10)
    expectSame("start stops before the end", [start.start, start.end], [2.9, 3])
    let end = SubtitleDrag.times(2, 3, .end, by: 20, from: 0, to: 10)
    expectSame("end stops with the clip", [end.start, end.end], [2, 10])
    colourChecks()
    cleanChecks()
    pullChecks()
    adoptChecks()
    missedLineChecks()
    var done = false
    Task { @MainActor in await addChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

/// A picture of four squares, so there is something to measure.
private func squares() -> CIImage {
    let colours = [CIColor(red: 0.2, green: 0.25, blue: 0.3), CIColor(red: 0.7, green: 0.5, blue: 0.4), CIColor(red: 0.4, green: 0.6, blue: 0.3), CIColor(red: 0.5, green: 0.5, blue: 0.5)]
    return colours.enumerated().reduce(CIImage.empty()) { all, c in
        CIImage(color: c.element).cropped(to: CGRect(x: (c.offset % 2) * 32, y: (c.offset / 2) * 32, width: 32, height: 32)).composited(over: all)
    }
}

@MainActor private func colourChecks() {
    let same = ColourStats(light: 0.5, contrast: 0.2, saturation: 0.2, warmth: 0.1)
    expectSame("equal pictures change nothing", ColourMatch.step(LookColour(), got: same, want: same), LookColour())
    let far = ColourMatch.step(LookColour(), got: ColourStats(light: 0, contrast: 0.02, saturation: 0.02, warmth: -1), want: ColourStats(light: 1, contrast: 0.5, saturation: 1, warmth: 1))
    expectSame("values stay within the sliders", [far.brightness, far.contrast, far.saturation, far.warmth], [0.5, 1.5, 2, 1])
    let flat = ColourMatch.step(LookColour(), got: ColourStats(), want: same)
    expectSame("a flat picture keeps contrast and saturation", [flat.contrast, flat.saturation], [1, 1])

    let plain = squares()
    var other = LookColour()
    other.brightness = 0.1; other.contrast = 1.2; other.saturation = 0.6; other.warmth = 0.4
    let want = ColourMatch.measure([plain], other), had = ColourMatch.measure([plain])
    expectSame("warmth makes the picture warmer", want.warmth > had.warmth, true)
    let got = ColourMatch.measure([plain], ColourMatch.fit([plain], to: want))
    let off = [got.light - want.light, got.contrast - want.contrast, got.saturation - want.saturation, got.warmth - want.warmth].map { abs($0) }.max()!
    if off >= 0.03 { print("colours off by", off, got, want) }
    expectSame("the fitted colours measure like the wanted ones", off < 0.03, true)
}

/// Spoken words with noise through the isolation unit: as long as before, and still to be heard.
@MainActor private func cleanChecks() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-clean-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let said = dir.appendingPathComponent("said.caf"), out = dir.appendingPathComponent("out.caf")
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", said.path, "--data-format=LEF32@48000", "This is a short test of the speech without its noise."]
    // A Mac without voices has nothing to check this with.
    guard (try? say.run()) != nil else { return }
    say.waitUntilExit()
    guard let before = try? AVAudioFile(forReading: said).length, before > 48_000 else { return }
    do {
        try SoundCleaning.isolate(said, to: out)
        let file = try AVAudioFile(forReading: out)
        expectSame("cleaned sound is as long as it was", file.length, before)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let data = buffer.floatChannelData![0]
        let rms = ((0..<Int(buffer.frameLength)).reduce(Float(0)) { $0 + data[$1] * data[$1] } / Float(buffer.frameLength)).squareRoot()
        if rms <= 0.02 { print("cleaned rms", rms) }
        expectSame("cleaned speech is still heard", rms > 0.02, true)
        // The app's way: the whole file, copied out in stereo first.
        let part = dir.appendingPathComponent("part.caf")
        var done = false, ok = false
        Task { @MainActor in
            ok = (try? await SoundCleaning.clean(said, to: part)) ?? false
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        expectSame("a whole file is cleaned", ok, true)
        let spoken = try AVAudioFile(forReading: said), made = (try? AVAudioFile(forReading: part).length) ?? 0
        let off = abs(Double(made) / 48_000 - Double(spoken.length) / spoken.processingFormat.sampleRate)
        expectSame("and has the file's own seconds", off < 0.1, true)
    } catch { expectSame("cleaning works", error.localizedDescription, "") }
}

@MainActor private func addChecks() async {
    // Pictures need not exist to be counted: they are not read when added.
    let files = (0..<40).map { URL(fileURLWithPath: "/nowhere/\($0).png") }
    let job = AddJob()
    let all = await job.load(files, taken: ["0"])
    expectSame("one cut per picture", all?.count ?? -1, 40)
    expectSame("taken names are left alone", all?.first?.id ?? "", "0-2")
    let stopped = Task { @MainActor in await job.load(files, taken: []) }
    while job.progress == nil { await Task.yield() }
    job.cancel()
    let got = await stopped.value
    expectSame("stopped adds nothing", got == nil, true)
    expectSame("and the bar is gone", job.progress == nil, true)
}

@MainActor private func pullChecks() {
    let body = """
    ## Summary
    - **Faster** start of the [list](https://example.com/list)
    - A bullet that
      goes on in `code`
    * [x] A ticked one

    ## Test plan
    - [ ] run the tests
    ## Notes
    1. Numbered
    🤖 Generated with a tool
    <!-- - hidden -->
    Co-Authored-By: someone
    """
    expectSame("points of a pull request", PullCards.points(body), ["Faster start of the list", "A bullet that goes on in code", "A ticked one", "Numbered"])
    expectSame("no bullets, no points", PullCards.points("Just text."), [])
    expectSame("six points at most, each cut short", PullCards.points(String(repeating: "- " + String(repeating: "a", count: 200) + "\n", count: 9)).map(\.count), Array(repeating: 120, count: 6))
}

/// A state taken back (a version, a draft) keeps what lies in `metadata.look`.
@MainActor private func adoptChecks() {
    let p = VideoProject(path: "")
    let state: [String: Any] = ["cuts": [["id": "a", "source": "a.mp4", "in_seconds": 0, "out_seconds": 2]],
                                "metadata": ["look": ["a": ["clean_sound": true]]]]
    p.adopt(state)
    expectSame("picture settings come back", p.cuts.first?.cleansSound ?? false, true)
    let written = (p.whole["metadata"] as? [String: Any])?["look"] as? [String: Any]
    expectSame("and are saved again", (written?["a"] as? [String: Any])?["clean_sound"] as? Bool ?? false, true)
}

/// A line the recognition missed, added at the playhead.
@MainActor private func missedLineChecks() {
    let p = VideoProject(path: "")
    p.adopt(["cuts": [["id": "a", "source": "a.mp4", "in_seconds": 1.0, "out_seconds": 11.0, "speed": 2.0, "volume": 0.0],
                      ["id": "b", "source": "b.mp4", "in_seconds": 4.0, "out_seconds": 10.0, "speed": 2.0]]])
    expectSame("subtitles: no line over a muted clip", [p.addSubtitle(at: 1) == nil, p.subtitleLines.isEmpty], [true, true])
    let key = p.addSubtitle(at: 6)
    expectSame("subtitles: two seconds from the playhead, in the source's time", p.subtitleLines.map { [$0.inS, $0.outS] }, [[6, 10]])
    expectSame("subtitles: the new line is in the list, ready to type in", [p.shownSubtitles.first?.start == 6, p.shownSubtitles.first?.end == 8, p.shownSubtitles.first?.key == key], [true, true, true])
    expectSame("subtitles: an empty line is not in the picture", SpeechText.single(p.shownSubtitles).isEmpty, true)
    p.setSubtitleText(p.shownSubtitles[0], "Hi Anna")
    expectSame("subtitles: typed, it is, and the row stays", [SpeechText.single(p.shownSubtitles).count == 1, p.shownSubtitles.first?.key == key], [true, true])
    expectSame("subtitles: the remembered list follows an edit", p.shownSingle.map(\.key), SpeechText.single(p.shownSubtitles).map(\.key))
    _ = p.addSubtitle(at: 7.9)
    expectSame("subtitles: at the end of a clip it starts early enough to be read", [p.subtitleLines.last?.inS ?? 0, p.subtitleLines.last?.outS ?? 0], [9, 10])
    p.dropDraft()
}
