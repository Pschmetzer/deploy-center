// The video editor's sound (app/VideoSound*.swift): waveforms, and the mix of preview and export.
import AppKit
import AVFoundation

@MainActor func suite_video_sound() {
    var done = false
    Task { @MainActor in await videoSoundChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

/// A mono WAV whose loudness `level` gives for every moment.
private func tone(_ url: URL, seconds: Double, level: (Double) -> Float) {
    let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 8000))!
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = level(Double(i) / 8000) * (i % 8 < 4 ? 1 : -1) }
    let file = try! AVAudioFile(forWriting: url, settings: format.settings)
    try! file.write(from: buffer)
}

@MainActor private func videoSoundChecks() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-sound-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let wav = dir.appendingPathComponent("m.wav")
    tone(wav, seconds: 2) { $0 < 1 ? 0.5 : 0 }

    let peaks = await Waveform.peaks(wav)
    expectSame("sound: a hundred peaks a second", peaks.count, 200)
    expectSame("sound: peaks of the loud and the silent half", [peaks[50] > 0.4, peaks[150] < 0.01], [true, true])
    expectSame("sound: bars of the part used", Waveform.bars(peaks, from: 0.5, to: 1.5, count: 4).map { $0 > 0.4 }, [true, true, false, false])
    expectSame("sound: silence past the end of the file", Waveform.bars(peaks, from: 3, to: 4, count: 2), [0, 0])

    expectSame("sound: a level as straight pieces", SoundMath.ramps([1, 2], total: 4) { t in t < 1 ? t : t < 2 ? 0.5 : 1 },
           [.init(start: 0, end: 1, from: 0, to: 1), .init(start: 1, end: 2, from: 0.5, to: 0.5), .init(start: 2, end: 4, from: 1, to: 1)])

    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("a.png"))
    let file = dir.appendingPathComponent("edit_decisions.json")
    try! Data(#"{"version":"1.0","cuts":[{"id":"a","source":"a.png","in_seconds":0,"out_seconds":2,"volume":0.5}],"audio":{"narration":{"segments":[{"asset_id":"m.wav","start_seconds":0.5,"end_seconds":1}]},"music":{"asset_id":"m.wav","volume":0.8,"fade_out_seconds":1}}}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false
    p.undo = undo
    func step(_ f: () -> Void) { undo.beginUndoGrouping(); f(); undo.endUndoGrouping() }
    await p.rebuild()
    expectSame("sound: one narration and the music", [p.sound.narration.count, p.sound.music == nil ? 0 : 1], [1, 1])
    func level(_ track: AVMutableCompositionTrack?, at t: Double) -> Float? {
        guard let track, let q = p.soundMix(p.sound)?.inputParameters.first(where: { $0.trackID == track.trackID }) else { return nil }
        var a: Float = 0, b: Float = 0, range = CMTimeRange.zero
        guard q.getVolumeRamp(for: CMTime(seconds: t, preferredTimescale: 600), startVolume: &a, endVolume: &b, timeRange: &range) else { return nil }
        return ((a + (b - a) * Float((t - range.start.seconds) / range.duration.seconds)) * 100).rounded() / 100
    }
    expectSame("sound: music fades out at its end", [level(p.sound.music, at: 0.5), level(p.sound.music, at: 1.5)], [0.8, 0.4])
    let uid = p.cuts[0].uid
    step { p.setSound(uid, "fade_in_seconds", 1) }
    expectSame("sound: a fade is kept in the cut", p.cuts[0].raw["fade_in_seconds"] as? Double, 1)
    step { p.setSound(uid, "volume", 1) }
    expectSame("sound: the usual volume leaves no field", p.cuts[0].raw["volume"] == nil, true)
    undo.undo()
    expectSame("sound: undo brings the volume back", p.cuts[0].volume, 0.5)
    step { p.setNarrationVolume(0.3) }
    await p.rebuild()
    expectSame("sound: narration at its volume, kept in the cut", [level(p.sound.narration.first, at: 0.7), Float(p.narrationVolume)], [0.3, 0.3])
    expectSame("sound: close stretches count as one", SoundMath.merged([3...4, 0...1, 1.2...2], gap: 0.5), [0...2, 3...4])
    expectSame("sound: music down under speech and back", [0.5, 0.75, 1, 2, 2.25, 3].map { SoundMath.duck($0, under: [1...2], gain: 0.2, attack: 0.5, release: 0.5) }.map { ($0 * 10).rounded() / 10 }, [1, 0.6, 0.2, 0.2, 0.6, 1])
    step { p.setDucking(on: true, db: 20) }
    expectSame("sound: ducking is kept with the music", ((p.music?["ducking"] as? [String: Any])?["reduction_db"] as? Double) ?? 0, 20)
    await p.rebuild()
    expectSame("sound: the music is quiet under the narration", level(p.sound.music, at: 0.7), 0.08)
    let take = p.narrationFile("wav")
    tone(take, seconds: 0.5) { _ in 0.5 }
    step { p.addNarration(take, at: 1.234) }
    await p.rebuild()
    expectSame("sound: a take becomes a segment beside the JSON", [p.sound.narration.count, p.soundRows().first?.parts.count ?? 0], [2, 2])
    expectSame("sound: the next take gets its own file", p.narrationFile("wav").lastPathComponent, "narration-2.wav")
    step { p.removeNarration(file: p.resolve("narration-1.wav"), at: 1.23) }
    await p.rebuild()
    expectSame("sound: and can be taken off again", p.sound.narration.count, 1)
    let drums = dir.appendingPathComponent("drums.wav")
    tone(drums, seconds: 4) { t in t >= 0.5 && t.truncatingRemainder(dividingBy: 0.5) < 0.05 ? 0.8 : 0.02 }
    let beats = SoundMath.beats(await Waveform.peaks(drums))
    expectSame("sound: a beat every half second", beats.map { ($0 * 10).rounded() / 10 }, [0.5, 1, 1.5, 2, 2.5, 3, 3.5])
    step { p.add(clips: 2) }
    let before = p.cuts.map(\.outS)
    step { p.cuts(on: [1.8, 3.6]) }
    expectSame("sound: cut points go to the beat, the end stays", p.cuts.map(\.outS), [1.8, 1.8, 2])
    undo.undo()
    expectSame("sound: in one step", p.cuts.map(\.outS), before)
}

private extension VideoProject {
    /// Copies of the first clip.
    func add(clips n: Int) { edit { for _ in 0..<n { cuts.append(VideoCut(raw: cuts[0].raw)) } } }
}
