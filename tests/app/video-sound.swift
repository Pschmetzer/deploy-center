// The video editor's sound (app/VideoSound*.swift): waveforms.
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
    expect("sound: a hundred peaks a second", peaks.count, 200)
    expect("sound: peaks of the loud and the silent half", [peaks[50] > 0.4, peaks[150] < 0.01], [true, true])
    expect("sound: bars of the part used", Waveform.bars(peaks, from: 0.5, to: 1.5, count: 4).map { $0 > 0.4 }, [true, true, false, false])
    expect("sound: silence past the end of the file", Waveform.bars(peaks, from: 3, to: 4, count: 2), [0, 0])
}
