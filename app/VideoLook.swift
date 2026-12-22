// Deploy Center — how the video editor's (VideoEditor.swift) clips look: where a picture sits in the frame.
// The model and its sums are here, the drawing in VideoLookRender.swift, the views in VideoLookView.swift.
//
// The cut file is checked against OpenMontage's schema, which allows no new keys in a cut: what it has a field for
// goes into `transform`, the rest into `metadata.look` by the cut's id (while open it lies in the cut as `look`,
// so it goes along with split, duplicate and copy).

import Foundation
import CoreGraphics

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

/// Where a picture sits: filling the frame or whole inside it, how large, and how far its middle is from the
/// frame's, in frame widths and heights (right and down).
struct Placement: Equatable {
    var fit = false, zoom = 1.0, x = 0.0, y = 0.0

    /// `transform.position`: "center", "x,y", with "fit " in front when the picture is whole.
    init(fit: Bool = false, zoom: Double = 1, x: Double = 0, y: Double = 0) { self.fit = fit; self.zoom = zoom; self.x = x; self.y = y }
    init(_ t: [String: Any]?) {
        let words = (t?["position"] as? String ?? "").split(separator: " ")
        fit = words.first == "fit"
        let at = words.last?.split(separator: ",").compactMap { Double($0) } ?? []
        if at.count == 2 { x = at[0]; y = at[1] }
        let s = num(t?["scale"]); if s > 0 { zoom = s }
    }
    /// Written over `t`; what says nothing new is left out, and a position given in words stays until it is moved.
    func written(into t: [String: Any]?) -> [String: Any]? {
        var out = t ?? [:]
        let old = Placement(t)
        if zoom != old.zoom { out["scale"] = abs(zoom - 1) < 0.001 ? nil : LookMath.round(zoom) }
        if fit != old.fit || x != old.x || y != old.y {
            let at = x == 0 && y == 0 ? "" : "\(LookMath.round(x)),\(LookMath.round(y))"
            let all = [fit ? "fit" : "", at].filter { !$0.isEmpty }.joined(separator: " ")
            out["position"] = all.isEmpty ? nil : all
        }
        return out.isEmpty ? nil : out
    }
}

/// What a phone app lays over an upright video: the margins to keep clear of text and faces, as parts of the frame.
/// The apps publish these for ads and move them now and then, so they are a guide, not a promise.
enum SafeArea: String, CaseIterable, Identifiable {
    case reels, tiktok, shorts
    static let key = "videoSafeArea"
    var id: String { rawValue }
    var name: String {
        switch self { case .reels: L("Reels", "Reels"); case .tiktok: L("TikTok", "TikTok"); case .shorts: L("Shorts", "Shorts") }
    }
    private var margins: (left: Double, top: Double, right: Double, bottom: Double) {
        switch self {
        case .reels: (0.06, 0.14, 0.06, 0.35)
        case .tiktok: (0.04, 0.07, 0.13, 0.25)
        case .shorts: (0.05, 0.15, 0.18, 0.35)
        }
    }
    /// The free part of a frame drawn at `video`.
    func free(in video: CGRect) -> CGRect {
        let m = margins
        return CGRect(x: video.minX + m.left * video.width, y: video.minY + m.top * video.height,
                      width: (1 - m.left - m.right) * video.width, height: (1 - m.top - m.bottom) * video.height)
    }
}

enum LookMath {
    static func round(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    /// From the pixels of a file (top left is 0,0; `turn` is its preferredTransform) to the frame.
    static func transform(natural: CGSize, turn: CGAffineTransform, frame: CGSize, _ p: Placement) -> CGAffineTransform {
        let shown = CGRect(origin: .zero, size: natural).applying(turn)
        guard shown.width > 0, shown.height > 0 else { return turn }
        let r = rect(box: shown.size, frame: frame, p), k = r.width / shown.width
        return turn.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
            .concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(translationX: r.minX, y: r.minY))
    }
    /// The rectangle a picture of size `box` covers in the frame.
    static func rect(box: CGSize, frame: CGSize, _ p: Placement) -> CGRect {
        let w = frame.width / box.width, h = frame.height / box.height
        let k = (p.fit ? min(w, h) : max(w, h)) * p.zoom
        return CGRect(x: (frame.width - box.width * k) / 2 + p.x * frame.width, y: (frame.height - box.height * k) / 2 + p.y * frame.height, width: box.width * k, height: box.height * k)
    }
    /// Where a frame of this shape lies inside a view, as the player draws it.
    static func inside(_ frame: CGSize, _ view: CGSize) -> CGRect {
        guard frame.width > 0, frame.height > 0 else { return .zero }
        let k = min(view.width / frame.width, view.height / frame.height)
        return CGRect(x: (view.width - frame.width * k) / 2, y: (view.height - frame.height * k) / 2, width: frame.width * k, height: frame.height * k)
    }
}

extension VideoCut {
    var placement: Placement {
        get { Placement(raw["transform"] as? [String: Any]) }
        set { raw["transform"] = newValue.written(into: raw["transform"] as? [String: Any]) }
    }
}

extension VideoCut {
    /// What OpenMontage's schema has no field for.
    var extra: [String: Any] {
        get { raw["look"] as? [String: Any] ?? [:] }
        set { raw["look"] = newValue.isEmpty ? nil : newValue }
    }
    private var motion: String { (raw["transform"] as? [String: Any])?["animation"] as? String ?? "" }
    /// How large at the start and the end. Without `zoom_end` the motions of OpenMontage's renderer count, as large as it makes them.
    var ramp: (from: Double, to: Double) {
        get {
            let z = placement.zoom
            if let e = extra["zoom_end"] as? NSNumber { return (z, e.doubleValue) }
            switch motion {
            case "zoom-in": return (z, z * 1.18)
            case "zoom-out": return (z * 1.18, z)
            case "ken-burns", "ken-burns-slow-zoom": return (z, z * 1.22)
            default: return (z, z)
            }
        }
        set {
            let zooms = ["zoom-in", "zoom-out", "ken-burns", "ken-burns-slow-zoom"].contains(motion), moving = abs(newValue.to - newValue.from) >= 0.001
            placement.zoom = newValue.from
            var t = raw["transform"] as? [String: Any] ?? [:]
            if moving { t["animation"] = newValue.to > newValue.from ? "zoom-in" : "zoom-out" } else if zooms { t["animation"] = nil }
            raw["transform"] = t.isEmpty ? nil : t
            extra["zoom_end"] = moving ? LookMath.round(newValue.to) : nil
        }
    }
    /// The placement when `progress` (0 to 1) of the clip has passed.
    func placement(at progress: Double) -> Placement {
        var p = placement
        let r = ramp
        p.zoom = r.from + (r.to - r.from) * min(1, max(0, progress))
        return p
    }
}

/// Moves `look` between the cuts in memory and `metadata.look` in the file.
enum LookStore {
    static func unpack(_ doc: inout [String: Any]) -> [VideoCut] {
        var meta = doc["metadata"] as? [String: Any]
        var kept = meta?["look"] as? [String: Any] ?? [:]
        let cuts = (doc["cuts"] as? [[String: Any]] ?? []).map { raw -> VideoCut in
            var c = VideoCut(raw: raw)
            if let l = kept[c.id] as? [String: Any] { c.extra = l }
            return c
        }
        for c in cuts { kept[c.id] = nil }
        if meta?["look"] != nil { meta?["look"] = kept.isEmpty ? nil : kept; doc["metadata"] = meta }
        return cuts
    }
    static func pack(_ cuts: [VideoCut], into doc: inout [String: Any]) {
        var meta = doc["metadata"] as? [String: Any] ?? [:]
        var all = meta["look"] as? [String: Any] ?? [:]
        // Also the cuts of the last Save: one deleted since leaves nothing behind.
        for id in (doc["cuts"] as? [[String: Any]] ?? []).compactMap({ $0["id"] as? String }) + cuts.map(\.id) { all[id] = nil }
        for c in cuts where !c.extra.isEmpty { all[c.id] = c.extra }
        if meta["look"] != nil || !all.isEmpty {
            meta["look"] = all.isEmpty ? nil : all
            doc["metadata"] = meta.isEmpty ? nil : meta
        }
        doc["cuts"] = cuts.map { c in var raw = c.raw; raw["look"] = nil; return raw }
    }
}

extension VideoProject {
    /// One change of a clip's look, one step for ⌘Z; nothing when it changes nothing.
    func look(_ uid: UUID, _ change: (inout VideoCut) -> Void) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        var c = cuts[i]
        change(&c)
        guard !NSDictionary(dictionary: c.raw).isEqual(to: cuts[i].raw) else { return }
        edit { cuts[i] = c }
    }
}
