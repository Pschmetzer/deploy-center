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

/// The ways from one clip to the next. `name` is what goes into the file: OpenMontage's renderer fades through
/// black for "fade".
enum TransitionKind: String, CaseIterable, Identifiable {
    case cross = "crossfade", black = "fade", slide
    var id: String { rawValue }
    var title: String {
        switch self { case .cross: L("Cross-fade", "Überblenden"); case .black: L("Fade through black", "Über Schwarz"); case .slide: L("Slide", "Schieben") }
    }
    /// What the names in a cut file mean here; nil is a hard cut, also for those the editor cannot draw.
    static func read(_ s: String) -> TransitionKind? {
        let s = s.lowercased()
        if s.contains("slide") { return .slide }
        if s.contains("cross") || s.contains("dissolve") { return .cross }
        return s.contains("fade") ? .black : nil
    }
}

/// A transition around a boundary between clips (or the start or end of the cut): half before, half after.
struct LookTransition: Equatable {
    let kind: TransitionKind, seconds: Double
}

enum LookMath {
    static func round(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    /// One entry per boundary of the primary cuts: before each, and behind the last. A cut's own `transition_in`
    /// counts, else the `transition_out` of the one before, else the file's `transitions` nearest to that boundary.
    /// No transition is longer than a clip it touches, and the clips keep their times.
    static func transitions(_ cuts: [VideoCut], global: [[String: Any]]) -> [LookTransition?] {
        let cuts = cuts.filter { $0.primary && $0.outS > $0.inS }
        guard !cuts.isEmpty else { return [] }
        var bounds = [0.0]
        for c in cuts { bounds.append(bounds[bounds.count - 1] + c.length) }
        var listed: [Int: [String: Any]] = [:]
        for g in global {
            let at = num(g["at_seconds"])
            listed[bounds.indices.min { abs(bounds[$0] - at) < abs(bounds[$1] - at) }!] = g
        }
        return bounds.indices.map { i in
            let next = i < cuts.count ? cuts[i] : nil, last = i > 0 ? cuts[i - 1] : nil
            let name: String, long: Double
            if let n = next, let s = n.raw["transition_in"] as? String { name = s; long = num(n.raw["transition_duration"]) }
            else if let l = last, let s = l.raw["transition_out"] as? String { name = s; long = num(l.raw["transition_duration"]) }
            else if let g = listed[i] { name = g["type"] as? String ?? ""; long = num(g["duration_seconds"]) }
            else { return nil }
            guard let kind = TransitionKind.read(name) else { return nil }
            let most = min(next?.length ?? .infinity, last?.length ?? .infinity)
            return LookTransition(kind: kind, seconds: min(long > 0 ? long : 0.5, most))
        }
    }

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
    /// The placement when `progress` (0 to 1) of the clip has passed. `box` is the clip's picture size and `frame`
    /// the video's: a followed face was looked for in the frame of back then, another one allows less movement.
    func placement(at progress: Double, box: CGSize? = nil, frame: CGSize = .zero) -> Placement {
        var p = placement
        let r = ramp
        let k = min(1, max(0, progress))
        p.zoom = r.from + (r.to - r.from) * k
        if follows, let at = LookMath.position(faceKeys, at: inS + (outS - inS) * k) {
            p.x = at.x; p.y = at.y
            if let box, box.width > 0, box.height > 0, frame.width > 0, frame.height > 0 {
                let most = LookMath.slack(box: box, frame: frame, p)
                p.x = min(most.x, max(-most.x, p.x)); p.y = min(most.y, max(-most.y, p.y))
            }
        }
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

extension LookMath {
    /// Two halves of a clip as it was split: no transition between them, and a slow zoom goes on where it was.
    static func parted(_ a: inout VideoCut, _ b: inout VideoCut) {
        let r = a.ramp, long = b.outS - a.inS
        a.raw["transition_out"] = nil; b.raw["transition_in"] = nil
        a.raw["fade_out_seconds"] = nil; b.raw["fade_in_seconds"] = nil
        guard r.from != r.to, long > 0 else { return }
        let middle = r.from + (r.to - r.from) * (a.outS - a.inS) / long
        a.ramp = (r.from, middle); b.ramp = (middle, r.to)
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

extension VideoProject {
    private var listedTransitions: [[String: Any]] { doc["transitions"] as? [[String: Any]] ?? [] }
    var transitions: [LookTransition?] { LookMath.transitions(cuts, global: listedTransitions) }

    /// The boundary before the clip (`out`: behind it, for the last one); nil when it is not on the main track.
    func boundary(_ uid: UUID, out: Bool) -> Int? {
        cuts.filter { $0.primary && $0.outS > $0.inS }.firstIndex { $0.uid == uid }.map { out ? $0 + 1 : $0 }
    }
    /// Sets the transition at that side of the clip; nil is a hard cut, said out loud where the file would else have one.
    func setTransition(_ uid: UUID, out: Bool, _ kind: TransitionKind?, seconds: Double) {
        let side = out ? "transition_out" : "transition_in"
        guard let i = cuts.firstIndex(where: { $0.uid == uid }), let b = boundary(uid, out: out) else { return }
        var changed = cuts
        changed[i].raw[side] = kind?.rawValue
        if kind != nil { changed[i].raw["transition_duration"] = LookMath.round(seconds) }
        else if LookMath.transitions(changed, global: listedTransitions)[b] != nil { changed[i].raw[side] = "cut" }
        look(uid) { $0 = changed[i] }
    }
}
