// Deploy Center — the sound of the video editor's sources as numbers: how loud it is, for finding silences.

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
}
