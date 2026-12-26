// The video editor's sound (app/VideoSound*.swift): waveforms, and the mix of preview and export.
import AppKit
import AVFoundation

@MainActor func suite_video_sound() {
    var done = false
    Task { @MainActor in await videoSoundChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    done = false
    Task { @MainActor in await videoMissingSoundChecks(); done = true }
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

    // OpenMontage's schema takes no new key in a cut, in `subtitles` or in `audio`; files saved before have them there.
    let old = dir.appendingPathComponent("old.json")
    try! Data(#"{"version":"1.0","cuts":[{"id":"a","source":"a.png","in_seconds":0,"out_seconds":2,"volume":0,"volume_unmuted":0.5,"fade_in_seconds":1}],"subtitles":{"lines":[{"source":"a.png","text":"Hi","in":0,"out":1}],"look":"box","burn":false},"audio":{"voice_level_db":-18}}"#.utf8).write(to: old)
    let was = VideoProject.read(old)!
    let q = VideoProject(path: old.path)
    q.undo = undo
    step { q.setSound(q.cuts[0].uid, "fade_out_seconds", 0.5) }
    undo.undo()
    expectSame("schema: undone on an old file, nothing is unsaved", q.dirty, false)
    step { q.setSound(q.cuts[0].uid, "fade_out_seconds", 0.5) }
    q.save()
    let written = VideoProject.read(old) ?? [:]
    expectSame("schema: no new key in a cut", (written["cuts"] as? [[String: Any]])?.first?.keys.sorted() ?? [], ["id", "in_seconds", "out_seconds", "source"])
    expectSame("schema: none in subtitles or audio", [written["subtitles"] == nil, written["audio"] == nil], [true, true])
    expectSame("schema: after Save all is still there", [q.dirty, q.subtitleLines.count == 1, q.voiceLevel == -18, q.cuts[0].volume == 0], [false, true, true, true])
    let r = VideoProject(path: old.path)
    expectSame("schema: the sound comes back from metadata", [r.cuts[0].volume, r.cuts[0].fadeIn, r.cuts[0].fadeOut, r.voiceLevel ?? 0], [0, 1, 0.5, -18])
    expectSame("schema: the subtitles too", [r.subtitleLines.map(\.text).joined(), r.subtitleLook.rawValue, "\(r.subtitlesInPicture)"], ["Hi", "box", "false"])
    expectSame("schema: the change list reads both layouts alike", CutDiff.changes(was, r.whole).map(\.name), ["a · fade_out_seconds"])
    r.mute([r.cuts[0].uid], false)
    expectSame("schema: unmute finds the level from before", r.cuts[0].volume, 0.5)
    r.edit { r.subtitles["place"] = "middle"; r.subtitles["size"] = "large" }
    expectSame("schema: place and size of the subtitles go to metadata too", [r.whole["subtitles"] == nil, r.subtitlePlace(for: .zero) == .middle, r.subtitleSize == .large], [true, true, true])
    r.dropDraft()
}

private extension VideoProject {
    /// Copies of the first clip.
    func add(clips n: Int) { edit { for _ in 0..<n { cuts.append(VideoCut(raw: cuts[0].raw)) } } }
}

/// A music or voice file that was moved is named, not left out without a word, and can be linked again.
@MainActor private func videoMissingSoundChecks() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-gone-\(UUID().uuidString)")
    let moved = dir.appendingPathComponent("moved")
    try! FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    tone(moved.appendingPathComponent("music.wav"), seconds: 2) { _ in 0.5 }
    tone(moved.appendingPathComponent("voice.wav"), seconds: 1) { _ in 0.5 }
    try! Data("not a sound".utf8).write(to: dir.appendingPathComponent("broken.wav"))
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("a.png"))
    let file = dir.appendingPathComponent("edit_decisions.json")
    try! Data(#"{"version":"1.0","cuts":[{"id":"a","source":"a.png","in_seconds":0,"out_seconds":2}],"audio":{"narration":{"segments":[{"asset_id":"voice.wav","start_seconds":0,"end_seconds":1},{"asset_id":"broken.wav","start_seconds":1,"end_seconds":2}]},"music":{"asset_id":"music.wav"}}}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false
    p.undo = undo
    await p.rebuild()
    expectSame("sound: moved and unreadable files are named", p.missing, ["broken.wav", "music.wav", "voice.wav"])
    undo.beginUndoGrouping()
    let linked = p.relink(to: VideoProject.files(below: moved))
    undo.endUndoGrouping()
    await p.rebuild()
    expectSame("sound: the moved files are linked again", linked, 2)
    expectSame("sound: only the unreadable one is left", p.missing, ["broken.wav"])
    expectSame("sound: music and voice are heard again", [p.sound.narration.count, p.sound.music == nil ? 0 : 1], [1, 1])
}
