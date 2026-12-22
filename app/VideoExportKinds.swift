// Deploy Center — the exports of the video editor that are not a video: the sound alone (M4A), one picture (PNG)
// and a GIF (ImageIO). The video export and what they share are in VideoExport.swift.

import AVFoundation
import ImageIO
import UniformTypeIdentifiers

struct ExportError: LocalizedError {
    let why: String
    var errorDescription: String? { why }
}

extension VideoProject {
    var hasSound: Bool { built?.0.tracks(withMediaType: .audio).isEmpty == false }

    /// The sound of the cut as the preview plays it.
    func writeSound(to out: URL) async -> ExportEnd {
        guard hasSound, let (comp, _, am) = built, let s = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
            return .failed(L("This cut has no sound.", "Dieser Schnitt hat keinen Ton."))
        }
        s.audioMix = am
        limit(s)
        return await run(s, to: out, as: .m4a)
    }

    /// The picture at `second` of the finished timeline, in the size of the cut.
    func writePicture(to out: URL, at second: Double) async -> ExportEnd {
        await staged(out) { tmp in
            let (gen, end) = try self.pictures()
            let at = CMTime(seconds: max(0, min(second, end - 1 / self.fps)), preferredTimescale: 600)
            let image = try await gen.image(at: at).image
            guard let d = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Self.noPicture }
            CGImageDestinationAddImage(d, image, nil)
            guard CGImageDestinationFinalize(d) else { throw Self.noPicture }
        }
    }

    /// A GIF that loops for ever, at most `GifPlan.side` pixels and `GifPlan.fps` pictures a second.
    func writeGif(to out: URL) async -> ExportEnd {
        await staged(out) { tmp in
            let (gen, end) = try self.pictures()
            guard let m = self.range.exported(total: end) else { throw Self.noPicture }
            if let why = GifPlan.problem(seconds: m.end - m.start) { throw ExportError(why: why) }
            gen.maximumSize = CGSize(width: GifPlan.side, height: GifPlan.side)
            let times = GifPlan.times(from: m.start, length: m.end - m.start)
            guard let d = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.gif.identifier as CFString, times.count, nil) else { throw Self.noPicture }
            CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]] as CFDictionary)
            let frame = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFDelayTime as String: 1 / GifPlan.fps]] as CFDictionary
            for (i, t) in times.enumerated() {
                try Task.checkCancellation()
                let image = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                CGImageDestinationAddImage(d, image, frame)
                self.progress = Double(i + 1) / Double(times.count)
            }
            guard CGImageDestinationFinalize(d) else { throw Self.noPicture }
        }
    }

    private static var noPicture: ExportError { ExportError(why: L("The picture could not be written.", "Das Bild ließ sich nicht schreiben.")) }

    /// Pictures of the composition as the preview shows it, and how long it is.
    private func pictures() throws -> (AVAssetImageGenerator, Double) {
        guard let (comp, vc, _) = built, comp.duration > .zero else { throw ExportError(why: L("There is nothing to export.", "Es gibt nichts zu exportieren.")) }
        let gen = AVAssetImageGenerator(asset: comp)
        gen.videoComposition = vc
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return (gen, comp.duration.seconds)
    }
}
