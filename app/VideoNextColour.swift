// Deploy Center — "Colours like clip …" of the video editor: a few pictures of two clips are measured, and the
// colour values of one (VideoLookColor.swift) are set until its numbers come close to the other's.

@preconcurrency import AVFoundation
import CoreImage
import SwiftUI

/// What a picture looks like as numbers, all 0…1: how light, how far from grey to grey, how colourful, how warm.
struct ColourStats: Equatable {
    var light = 0.0, contrast = 0.0, saturation = 0.0, warmth = 0.0
}

enum ColourMatch {
    static func stats(rgba: [UInt8]) -> ColourStats {
        var light = 0.0, squares = 0.0, saturation = 0.0, warmth = 0.0, n = 0.0
        for i in stride(from: 0, to: rgba.count - 3, by: 4) {
            let r = Double(rgba[i]) / 255, g = Double(rgba[i + 1]) / 255, b = Double(rgba[i + 2]) / 255
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            light += y; squares += y * y; saturation += max(r, g, b) - min(r, g, b); warmth += r - b; n += 1
        }
        guard n > 0 else { return ColourStats() }
        return ColourStats(light: light / n, contrast: max(0, squares / n - (light / n) * (light / n)).squareRoot(), saturation: saturation / n, warmth: warmth / n)
    }

    /// The next, closer values when `now` gives pictures that measure `got` and `want` is wanted. Within the sliders.
    static func step(_ now: LookColour, got: ColourStats, want: ColourStats) -> LookColour {
        func within(_ v: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, v)) }
        var c = now
        c.brightness = within(c.brightness + want.light - got.light, -0.5, 0.5)
        // A flat or grey picture says nothing about contrast or saturation.
        if got.contrast > 0.01 { c.contrast = within(c.contrast * want.contrast / got.contrast, 0.5, 1.5) }
        if got.saturation > 0.01 { c.saturation = within(c.saturation * want.saturation / got.saturation, 0, 2) }
        c.warmth = within(c.warmth + (want.warmth - got.warmth) * 1.5, -1, 1)
        return c
    }

    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    /// The numbers of pictures with `colour` on them, all counted as one.
    static func measure(_ pictures: [CIImage], _ colour: LookColour = LookColour()) -> ColourStats {
        var all: [UInt8] = []
        for p in pictures where !p.extent.isEmpty && !p.extent.isInfinite {
            let side = 64
            let small = colour.apply(p)
                .transformed(by: CGAffineTransform(translationX: -p.extent.minX, y: -p.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(side) / p.extent.width, y: CGFloat(side) / p.extent.height))
            var bytes = [UInt8](repeating: 0, count: side * side * 4)
            context.render(small, toBitmap: &bytes, rowBytes: side * 4, bounds: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBA8, colorSpace: nil)
            all += bytes
        }
        return stats(rgba: all)
    }

    /// The colour values that make `pictures` measure like `want`.
    static func fit(_ pictures: [CIImage], to want: ColourStats) -> LookColour {
        var c = LookColour()
        for _ in 0..<8 { c = step(c, got: measure(pictures, c), want: want) }
        return c
    }

    /// Three pictures from a clip's part of its file; the picture itself for a still.
    static func pictures(_ file: URL, inS: Double, outS: Double, still: Bool) async -> [CIImage] {
        if still { return CIImage(contentsOf: file).map { [$0] } ?? [] }
        let make = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        make.appliesPreferredTrackTransform = true
        make.maximumSize = CGSize(width: 320, height: 320)
        var out: [CIImage] = []
        for part in [0.2, 0.5, 0.8] {
            if let image = try? await make.image(at: CMTime(seconds: inS + (outS - inS) * part, preferredTimescale: 600)).image { out.append(CIImage(cgImage: image)) }
        }
        return out
    }
}

extension VideoProject {
    /// Gives the clip the colours the other one is seen with, as one step to undo.
    func matchColours(_ uid: UUID, like other: UUID) async {
        guard let mine = cuts.first(where: { $0.uid == uid }), let theirs = cuts.first(where: { $0.uid == other }),
              let mineFile = files[mine.source], let theirFile = files[theirs.source] else { note = L("A file is missing.", "Eine Datei fehlt."); return }
        let a = (mine.inS, mine.outS, Self.isStill(mineFile)), b = (theirs.inS, theirs.outS, Self.isStill(theirFile)), seen = theirs.colour
        let found = await Task.detached { () -> LookColour? in
            let wanted = await ColourMatch.pictures(theirFile, inS: b.0, outS: b.1, still: b.2)
            let own = await ColourMatch.pictures(mineFile, inS: a.0, outS: a.1, still: a.2)
            guard !wanted.isEmpty, !own.isEmpty else { return nil }
            return ColourMatch.fit(own, to: ColourMatch.measure(wanted, seen))
        }.value
        guard let found else { note = L("The pictures could not be read.", "Die Bilder ließen sich nicht lesen."); return }
        look(uid) { $0.colour = found }
    }
}

/// Above the colour sliders of the clip inspector (VideoLookView.swift).
struct ColoursLikeMenu: View {
    @ObservedObject var p: VideoProject
    let uid: UUID
    @State private var looking = false

    var body: some View {
        let others = p.cuts.filter { $0.primary && $0.uid != uid }
        HStack {
            Menu(L("Colours like …", "Farben wie …")) {
                ForEach(others) { c in
                    Button(c.uid == p.cuts.first(where: \.primary)?.uid ? L("The first clip", "Der erste Clip") + " (\(c.id))" : L("Clip ", "Clip ") + c.id) {
                        looking = true
                        Task { await p.matchColours(uid, like: c.uid); looking = false }
                    }
                }
            }
            .disabled(looking || others.isEmpty)
            .help(L("Sets brightness, contrast, warmth and saturation so this clip looks like another one", "Stellt Helligkeit, Kontrast, Wärme und Sättigung so ein, dass dieser Clip wie ein anderer aussieht"))
            if looking { ProgressView().controlSize(.small) }
        }
    }
}
