// Deploy Center — splitting a long clip in the video editor (VideoEditor.swift) where the scene changes: small grey
// pictures of it, four a second, and where one differs much from the one before. The finds are ticked in a list first.

import SwiftUI
import AVFoundation

extension LookMath {
    /// The seconds where a new scene begins: the pictures differ by more than `much` (of 255) on average, at least a
    /// second after the change before and before the end.
    static func sceneChanges(_ pictures: [(second: Double, grey: [UInt8])], much: Double = 30) -> [Double] {
        guard let first = pictures.first, let end = pictures.last else { return [] }
        var out: [Double] = [], last = first.second
        for (a, b) in zip(pictures, pictures.dropFirst()) where a.grey.count == b.grey.count && !a.grey.isEmpty {
            let off = Double(zip(a.grey, b.grey).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.grey.count)
            if off > much, b.second - last >= 1, end.second - b.second >= 0.5 { out.append(b.second); last = b.second }
        }
        return out
    }
}

extension VideoProject {
    /// Where the scene changes in what the clip shows of its file, in seconds of the file.
    func sceneChanges(_ uid: UUID) async -> [Double] {
        guard let c = cuts.first(where: { $0.uid == uid }), let file = resolve(c.source), !Self.isStill(file) else { return [] }
        return LookMath.sceneChanges(await Self.smallPictures(file, from: c.inS, to: c.outS))
    }

    nonisolated static func smallPictures(_ file: URL, from: Double, to: Double) async -> [(second: Double, grey: [UInt8])] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 128, height: 128)
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        var out: [(second: Double, grey: [UInt8])] = []
        for s in stride(from: from, to: to, by: 0.25) {
            if Task.isCancelled { break }
            guard let img = try? await g.image(at: CMTime(seconds: s, preferredTimescale: 600)).image else { continue }
            var grey = [UInt8](repeating: 0, count: 32 * 18)
            grey.withUnsafeMutableBytes {
                CGContext(data: $0.baseAddress, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                    .draw(img, in: CGRect(x: 0, y: 0, width: 32, height: 18))
            }
            out.append((s, grey))
        }
        return out
    }

    /// Cuts the clip into pieces at these seconds of its file, one step for ⌘Z.
    func split(_ uid: UUID, atSource: [Double]) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        let c = cuts[i], at = atSource.sorted().filter { $0 > c.inS + 0.05 && $0 < c.outS - 0.05 }
        guard !at.isEmpty else { return }
        var used = Set(cuts.map(\.id)), pieces: [VideoCut] = [], rest = c
        for s in at {
            var next = VideoCut(raw: rest.raw), first = rest
            first.outS = s; next.inS = s
            LookMath.parted(&first, &next)
            next.raw["id"] = Self.freeID("\(c.id)-\(pieces.count + 2)", used); used.insert(next.id)
            pieces.append(first); rest = next
        }
        pieces.append(rest)
        edit { cuts.replaceSubrange(i...i, with: pieces) }
    }
}

/// In the clip's inspector: look for scene changes, tick the ones to cut at.
struct SceneSplitter: View {
    let p: VideoProject
    let uid: UUID
    @State private var found: [Double]?
    @State private var off: Set<Double> = []
    @State private var looking = false

    var body: some View {
        if looking { ProgressView().controlSize(.small) }
        else if let found {
            if found.isEmpty { Text(L("No scene change found.", "Kein Szenenwechsel gefunden.")).foregroundStyle(.secondary) }
            else {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(found, id: \.self) { s in
                            Toggle(TimelineMath.label(s, digits: 2), isOn: Binding(get: { !off.contains(s) }, set: { if $0 { off.remove(s) } else { off.insert(s) } }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 120)
                Button(L("Split there", "Dort teilen")) { p.split(uid, atSource: found.filter { !off.contains($0) }); self.found = nil }
                    .disabled(off.count == found.count)
            }
        } else {
            Button(L("Find scene changes", "Szenenwechsel suchen")) { looking = true; Task { found = await p.sceneChanges(uid); looking = false } }
        }
    }
}
