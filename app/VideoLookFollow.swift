// Deploy Center — portrait from landscape in the video editor (VideoEditor.swift): where the face is, about twice a
// second of the clip (Vision), smoothed into positions the picture moves along. They are kept in the clip's seconds,
// so trimming and splitting leave them right, and can be switched off.

import SwiftUI
import AVFoundation
import Vision

extension LookMath {
    /// Position keys `[second, x, y]` that keep the faces in the middle without showing past the picture's edges.
    /// `faces`: the middle of the face at a second of the file, in parts of the picture from its top left; nil where
    /// there is none, then the nearest one before counts.
    static func follow(_ faces: [(second: Double, face: CGPoint?)], box: CGSize, frame: CGSize, _ p: Placement) -> [[Double]] {
        guard var last = faces.compactMap(\.face).first, box.width > 0, box.height > 0 else { return [] }
        var path = faces.map { f -> CGPoint in last = f.face ?? last; return last }
        // There and back again, so the picture neither jumps nor lags behind.
        for order in [Array(path.indices), Array(path.indices.reversed())] {
            var at = path[order[0]]
            for i in order { at = CGPoint(x: at.x + (path[i].x - at.x) * 0.45, y: at.y + (path[i].y - at.y) * 0.45); path[i] = at }
        }
        let r = rect(box: box, frame: frame, Placement(fit: p.fit, zoom: p.zoom)), most = slack(box: box, frame: frame, p)
        return zip(faces, path).map { f, c in
            [round(f.second), round(min(most.x, max(-most.x, (0.5 - c.x) * r.width / frame.width))), round(min(most.y, max(-most.y, (0.5 - c.y) * r.height / frame.height)))]
        }
    }
    /// How far the picture can move either way, in parts of the frame, before an edge of it shows.
    static func slack(box: CGSize, frame: CGSize, _ p: Placement) -> (x: Double, y: Double) {
        let r = rect(box: box, frame: frame, Placement(fit: p.fit, zoom: p.zoom))
        return (max(0, r.width - frame.width) / 2 / frame.width, max(0, r.height - frame.height) / 2 / frame.height)
    }
    /// The position at a second, between the two keys around it.
    static func position(_ keys: [[Double]], at second: Double) -> (x: Double, y: Double)? {
        let keys = keys.filter { $0.count == 3 }
        guard let first = keys.first, let last = keys.last else { return nil }
        guard second > first[0] else { return (first[1], first[2]) }
        guard let i = keys.firstIndex(where: { $0[0] >= second }) else { return (last[1], last[2]) }
        let a = keys[i - 1], b = keys[i], k = (second - a[0]) / max(0.001, b[0] - a[0])
        return (a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k)
    }
}

extension VideoCut {
    var faceKeys: [[Double]] { ((extra["follow"] as? [String: Any])?["keys"] as? [[NSNumber]] ?? []).map { $0.map(\.doubleValue) } }
    var follows: Bool {
        get { (extra["follow"] as? [String: Any])?["on"] as? Bool == true }
        set { if var f = extra["follow"] as? [String: Any] { f["on"] = newValue; extra["follow"] = f } }
    }
    mutating func setFace(_ keys: [[Double]]) { extra["follow"] = ["on": true, "keys": keys] }
}

extension VideoProject {
    /// Looks for the face through the clip and moves the picture along with it.
    func followFace(_ uid: UUID) async {
        guard let c = cuts.first(where: { $0.uid == uid }), let file = resolve(c.source), !Self.isStill(file) else { return }
        let faces = await Self.faces(file, from: c.inS, to: c.outS)
        let asset = AVURLAsset(url: file)
        guard let v = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await v.load(.naturalSize), let turn = try? await v.load(.preferredTransform),
              let now = cuts.first(where: { $0.uid == uid }) else { return }
        let keys = LookMath.follow(faces, box: CGRect(origin: .zero, size: natural).applying(turn).size, frame: overlayFrame, now.placement)
        guard !keys.isEmpty else { note = L("No face found in this clip.", "In diesem Clip ist kein Gesicht zu finden."); return }
        look(uid) { $0.setFace(keys) }
    }

    nonisolated static func faces(_ file: URL, from: Double, to: Double) async -> [(second: Double, face: CGPoint?)] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 960, height: 960)
        var out: [(second: Double, face: CGPoint?)] = []
        for s in stride(from: from, to: to, by: 0.5) {
            if Task.isCancelled { break }
            guard let img = try? await g.image(at: CMTime(seconds: s, preferredTimescale: 600)).image else { continue }
            let request = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: img).perform([request])
            // The largest one; Vision counts from the bottom.
            let box = request.results?.map(\.boundingBox).max { $0.width * $0.height < $1.width * $1.height }
            out.append((s, box.map { CGPoint(x: $0.midX, y: 1 - $0.midY) }))
        }
        return out
    }
}
