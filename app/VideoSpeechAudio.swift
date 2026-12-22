// Deploy Center — the sound of the video editor's sources as numbers: how loud it is, for finding silences,
// and a copy of a clip's sound at a fixed level.

@preconcurrency import AVFoundation

enum SpeechAudio {
    /// The sound of a file as floats, piece by piece, channels side by side. False when it cannot be read.
    static func read(_ asset: AVAsset, range: CMTimeRange? = nil, rate: Double, channels: Int, _ take: ([Float]) throws -> Void) async throws -> Bool {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return false }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        if let range { reader.timeRange = range }
        guard reader.canAdd(out) else { return false }
        reader.add(out)
        guard reader.startReading() else { return false }
        defer { reader.cancelReading() }
        while let buffer = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            guard bytes >= MemoryLayout<Float>.size else { continue }
            var samples = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
            let status = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            if status == kCMBlockBufferNoErr { try take(samples) }
        }
        return reader.status == .completed
    }

    /// The level (dBFS) of every 50 ms of a file; nil when it has no sound.
    static func levels(_ file: URL) async throws -> [Float]? {
        var out: [Float] = [], sum: Float = 0, n = 0
        guard try await read(AVURLAsset(url: file), rate: 16_000, channels: 1, { samples in
            for x in samples {
                sum += x * x; n += 1
                if n == 800 { out.append(10 * log10(max(sum / 800, 1e-10))); sum = 0; n = 0 }
            }
        }) else { return nil }
        return out
    }

    /// Writes the sound of `range` to `out`, raised or lowered to `target` dBFS. False when there is none to write.
    static func level(_ file: URL, range: CMTimeRange, target: Double, to out: URL) async throws -> Bool {
        let asset = AVURLAsset(url: file), rate = 48_000.0, window = 4_800   // 50 ms of two channels
        var squares: [Float] = [], sum: Float = 0, n = 0, peak: Float = 0
        guard try await read(asset, range: range, rate: rate, channels: 2, { samples in
            for x in samples {
                peak = max(peak, abs(x)); sum += x * x; n += 1
                if n == window { squares.append(sum / Float(window)); sum = 0; n = 0 }
            }
        }) else { return false }
        let gain = SpeechText.gain(squares: squares, peak: peak, target: target)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true) else { return false }
        // Closed, and so whole, when `writer` is gone at the end of this function.
        let writer = try AVAudioFile(forWriting: out, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: true)
        return try await read(asset, range: range, rate: rate, channels: 2) { samples in
            let frames = AVAudioFrameCount(samples.count / 2)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let data = buffer.floatChannelData else { return }
            buffer.frameLength = frames
            for i in 0..<Int(frames) * 2 { data[0][i] = samples[i] * gain }
            try writer.write(from: buffer)
        }
    }
}
