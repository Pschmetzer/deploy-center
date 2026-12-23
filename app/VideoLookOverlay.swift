// Deploy Center — pictures over the video editor's (VideoEditor.swift) cut: cuts whose `layer` is not primary and
// the entries of the file's `overlays`, which say when (`start_seconds`, `end_seconds`) and where (`position`).
// An entry belongs to the cut whose id or source is its `asset_id`; a cut without one plays from `in_seconds` on.

import SwiftUI

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

struct LookOverlay: Identifiable {
    /// Its cut, and its place in the file's `overlays`; one of the two is there.
    let cut: VideoCut?, entry: Int?
    let source: String
    let start: Double, length: Double
    /// `position` of the entry: x, y, width, height.
    let position: [String: Any]?
    let opacity: Double
    var id: String { entry.map { "entry-\($0)" } ?? cut?.uid.uuidString ?? source }
    /// A `background` cut lies under the main track.
    var below: Bool { cut?.raw["layer"] as? String == "background" }
}

extension LookMath {
    /// Where an overlay's `position` puts a picture of size `natural`: pixels of the frame, or parts of it when no
    /// value is above 1. Without a width or height the picture keeps its shape, without both its size.
    static func overlayRect(_ position: [String: Any], natural: CGSize, frame: CGSize) -> CGRect {
        let parts = ["x", "y", "width", "height"].allSatisfy { num(position[$0]) <= 1 }
        let x = num(position["x"]) * (parts ? frame.width : 1), y = num(position["y"]) * (parts ? frame.height : 1)
        var w = num(position["width"]) * (parts ? frame.width : 1), h = num(position["height"]) * (parts ? frame.height : 1)
        let shape = natural.height > 0 && natural.width > 0 ? natural.width / natural.height : 1
        if w <= 0 { w = h > 0 ? h * shape : natural.width }
        if h <= 0 { h = w / shape }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// `position` in a frame of `old` pixels, carried over into one of `new`: corners stay corners and the middle
    /// the middle, the picture keeps its shape and (between frames with the same short side) its size, and what was
    /// inside stays inside. Written as it was read, in pixels or in parts of the frame.
    static func moved(_ position: [String: Any], natural: CGSize, from old: CGSize, to new: CGSize) -> [String: Any] {
        let r = overlayRect(position, natural: natural, frame: old)
        var k = min(new.width, new.height) / min(old.width, old.height)
        if r.width <= old.width && r.height <= old.height { k = min(k, new.width / r.width, new.height / r.height) }
        let w = r.width * k, h = r.height * k
        func along(_ at: CGFloat, _ free: CGFloat, _ room: CGFloat) -> CGFloat { (free > 0 ? at / free : 0.5) * room }
        let x = along(r.minX, old.width - r.width, new.width - w), y = along(r.minY, old.height - r.height, new.height - h)
        // A part above 1 would read as pixels: what outgrows the new frame is written in pixels.
        let parts = ["x", "y", "width", "height"].allSatisfy { num(position[$0]) <= 1 }
            && max(x / new.width, y / new.height, w / new.width, h / new.height) <= 1
        func written(_ v: CGFloat, _ whole: CGFloat) -> Any { parts ? Double(v / whole) as Any : Int(v.rounded()) as Any }
        var out = position
        out["x"] = written(x, new.width); out["y"] = written(y, new.height)
        if num(position["width"]) > 0 { out["width"] = written(w, new.width) }
        if num(position["height"]) > 0 { out["height"] = written(h, new.height) }
        // Without a size the picture has its own: one that had to shrink needs it written down.
        if k < 1, num(position["width"]) <= 0, num(position["height"]) <= 0 { out["width"] = written(w, new.width) }
        return out
    }
}

extension VideoProject {
    private var entries: [[String: Any]] {
        get { doc["overlays"] as? [[String: Any]] ?? [] }
        set { doc["overlays"] = newValue.isEmpty ? nil : newValue }
    }
    private func belongs(_ e: [String: Any], _ c: VideoCut) -> Bool { !c.primary && [c.id, c.source].contains(e["asset_id"] as? String ?? "") }

    var overlays: [LookOverlay] {
        var used = Set<UUID>()
        var out = entries.enumerated().map { i, e -> LookOverlay in
            let c = cuts.first { belongs(e, $0) && !used.contains($0.uid) }
            if let c { used.insert(c.uid) }
            let start = num(e["start_seconds"])
            return LookOverlay(cut: c, entry: i, source: c?.source ?? e["asset_id"] as? String ?? "", start: start, length: max(0, num(e["end_seconds"]) - start),
                           position: e["position"] as? [String: Any], opacity: e["opacity"] == nil ? 1 : num(e["opacity"]))
        }
        for c in cuts where !c.primary && !used.contains(c.uid) {
            out.append(LookOverlay(cut: c, entry: nil, source: c.source, start: c.inS, length: c.length, position: nil, opacity: 1))
        }
        return out
    }

    /// The overlays' places count in the frame: another format carries them over.
    func moveOverlays(from old: CGSize, to new: CGSize?) {
        // A frame without a size (a clip whose picture size did not load) gives nothing to count from.
        guard let new, new != old, min(old.width, old.height, new.width, new.height) > 0, !entries.isEmpty else { return }
        var all = entries
        for o in overlays {
            if let i = o.entry, let p = o.position { all[i]["position"] = LookMath.moved(p, natural: overlaySizes[o.source] ?? old, from: old, to: new) }
        }
        entries = all
    }

    /// Writes an overlay's time or place into its entry, making one for a cut that had none. One step for ⌘Z.
    func setOverlay(_ o: LookOverlay, start: Double? = nil, length: Double? = nil, position: [String: Any]? = nil) {
        var all = entries
        let from = max(0, LookMath.round(start ?? o.start)), long = max(0.1, length ?? o.length)
        var e = o.entry.map { all[$0] } ?? ["asset_id": o.cut?.id ?? o.source, "position": ["x": 0, "y": 0]]
        e["start_seconds"] = from; e["end_seconds"] = LookMath.round(from + long)
        if let position { e["position"] = position }
        if let i = o.entry { all[i] = e } else { all.append(e) }
        guard !NSDictionary(dictionary: ["o": all]).isEqual(to: ["o": entries]) else { return }
        edit { entries = all }
    }
    /// An overlay's rectangle in the frame; the picture's shape is taken as noted by the last preview.
    func overlayBox(_ o: LookOverlay) -> CGRect { LookMath.overlayRect(o.position ?? [:], natural: overlaySizes[o.source] ?? overlayFrame, frame: overlayFrame) }
    /// The frame `position` counts in.
    var overlayFrame: CGSize { built?.1?.renderSize ?? Self.frame(doc) ?? CGSize(width: 1080, height: 1920) }

    /// Takes a clip off the main track and shows it over it, at its old time, in the middle.
    func showAsOverlay(_ uid: UUID) {
        // The last clip of the main track stays: over nothing there is nothing to see.
        guard let i = cuts.firstIndex(where: { $0.uid == uid }), cuts[i].primary, cuts.filter(\.primary).count > 1 else { return }
        let start = starts()[uid] ?? 0, c = cuts[i], f = overlayFrame
        edit {
            cuts[i].raw["layer"] = "overlay"
            entries.append(["asset_id": c.id, "start_seconds": LookMath.round(start), "end_seconds": LookMath.round(start + c.length),
                            "position": ["x": Int(f.width * 0.3), "y": Int(f.height * 0.3), "width": Int(f.width * 0.4)]])
        }
    }
    func backToMain(_ uid: UUID) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }), !cuts[i].primary else { return }
        let c = cuts[i]
        edit {
            entries.removeAll { belongs($0, c) }
            cuts[i].raw["layer"] = nil
        }
    }

    /// With the clips: entries and listed transitions move as `to` says, and the entry of a deleted cut goes too.
    func followLook(_ old: [VideoCut], _ to: (Double) -> Double) {
        if let all = doc["transitions"] as? [[String: Any]] { doc["transitions"] = all.map { x -> [String: Any] in var y = x; y["at_seconds"] = to(num(x["at_seconds"])); return y } }
        let gone = old.filter { o in !o.primary && !cuts.contains { $0.uid == o.uid } }.map(\.id)
        guard !entries.isEmpty else { return }
        entries = entries.filter { !gone.contains($0["asset_id"] as? String ?? "") }.map { x -> [String: Any] in
            var y = x
            let start = num(x["start_seconds"]), by = to(start) - start
            if abs(by) >= 0.01 { y["start_seconds"] = start + by; y["end_seconds"] = num(x["end_seconds"]) + by }
            return y
        }
    }
}

/// The overlays on the timeline: drag one to another time.
struct LookOverlayRow: View {
    @ObservedObject var p: VideoProject
    let pps: Double
    @Binding var selected: UUID?
    @State private var drag: (id: String, dx: Double)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(p.overlays) { o in
                let name = o.cut?.id ?? (o.source as NSString).lastPathComponent
                Text(name).font(.caption2).lineLimit(1).padding(.horizontal, 4)
                    .frame(width: max(2, o.length * pps - 1), height: 16, alignment: .leading)
                    .background(Color.purple.opacity(o.cut?.uid == selected && selected != nil ? 0.7 : 0.35), in: RoundedRectangle(cornerRadius: 3))
                    .contentShape(Rectangle())
                    .onTapGesture { selected = o.cut?.uid; p.clock.scrub(to: o.start) }
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .onChanged { v in p.player.pause(); drag = (o.id, v.translation.width) }
                        .onEnded { v in drag = nil; p.setOverlay(o, start: o.start + v.translation.width / pps) })
                    .offset(x: o.start * pps + (drag?.id == o.id ? drag?.dx ?? 0 : 0))
                    .accessibilityLabel(name).accessibilityAddTraits(.isButton)
            }
        }
        .frame(height: 16, alignment: .topLeading)
    }
}
