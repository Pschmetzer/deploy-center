// Deploy Center — the waveforms of the video editor's timeline: loudness peaks of a file, read once in the
// background and kept, drawn for the part of it that is used.

import SwiftUI
import AVFoundation

enum Waveform {
    /// Peaks a second.
    static let rate = 100.0

    /// The loudest sample of every hundredth of a second, 0…1; empty when the file has no sound.
    static func read(_ url: URL) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 8000])
        reader.add(out)
        guard reader.startReading() else { return [] }
        var peaks: [Float] = [], top: Int32 = 0, n = 0
        while let buffer = out.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            var samples = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            guard samples.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }) == noErr else { break }
            for s in samples {
                top = max(top, abs(Int32(s))); n += 1
                if n == 80 { peaks.append(Float(top) / 32768); top = 0; n = 0 }
            }
        }
        if n > 0 { peaks.append(Float(top) / 32768) }
        return peaks
    }

    /// `count` bars for the seconds `from`…`to` of a file, each the loudest peak it covers; silence past the end.
    static func bars(_ peaks: [Float], from: Double, to: Double, count: Int) -> [Float] {
        guard count > 0, to > from else { return [] }
        let step = (to - from) / Double(count) * rate
        return (0..<count).map { i in
            let a = max(0, Int(from * rate + Double(i) * step)), b = min(peaks.count, max(a + 1, Int(from * rate + Double(i + 1) * step)))
            return a < b ? peaks[a..<b].max() ?? 0 : 0
        }
    }

    @MainActor private static var kept: [String: Task<[Float], Never>] = [:]
    @MainActor static func peaks(_ url: URL) async -> [Float] {
        let day = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(day)"
        let task = kept[key] ?? Task.detached(priority: .utility) { await read(url) }
        kept[key] = task
        return await task.value
    }
}

/// The waveform of seconds `from`…`to` of a file, as wide as its place.
struct WaveView: View {
    let file: URL?
    let from: Double, to: Double
    @State private var peaks: [Float] = []

    var body: some View {
        Canvas { g, size in
            guard !peaks.isEmpty else { return }
            let bars = Waveform.bars(peaks, from: from, to: to, count: Int(size.width / 2))
            var path = Path()
            for (i, v) in bars.enumerated() {
                let h = max(1, Double(v) * size.height)
                path.addRect(CGRect(x: Double(i) * 2, y: (size.height - h) / 2, width: 1, height: h))
            }
            g.fill(path, with: .color(.white.opacity(0.85)))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: file) { if let file { peaks = await Waveform.peaks(file) } else { peaks = [] } }
    }
}
