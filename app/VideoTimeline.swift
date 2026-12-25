// Deploy Center — the timeline of the video editor (VideoEditor.swift): a ruler with a playhead to drag, the clips
// as strips of pictures (drag one to move it, drag its edges to trim it), narration and music under them, a zoom,
// and the keys editors know: space, ← →, J K L, Home and End.

import SwiftUI
import AVFoundation

/// The player's time as something a view can follow. Apart from the project, so a running preview redraws only the playhead.
final class PlayClock: ObservableObject {
    @Published var now = 0.0
    private let player: AVPlayer
    private var token: Any?
    private var next: CMTime?
    private var seeking = false

    init(_ player: AVPlayer) {
        self.player = player
        token = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            guard let self, !self.seeking, t.isNumeric else { return }
            self.now = t.seconds
        }
    }
    deinit { if let token { player.removeTimeObserver(token) } }

    /// Goes to `s`. While one seek is under way only the last wish is kept, so dragging shows pictures all along.
    func scrub(to s: Double) {
        now = s
        next = CMTime(seconds: s, preferredTimescale: 600)
        if !seeking { step() }
    }
    private func step() {
        guard let t = next else { seeking = false; return }
        next = nil; seeking = true
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { self?.step() } }
    }
}

enum TimelineMath {
    /// Points per second: the whole cut fits at zoom 1. No wider than a layer may be drawn.
    static func scale(total: Double, width: Double, zoom: Double) -> Double {
        let fit = width / max(total, 0.1)
        return max(fit, min(fit * zoom, 240, 16_000 / max(total, 0.1)))
    }
    /// Seconds between two numbers on the ruler, at least 56 points apart.
    static func tick(_ pps: Double) -> Double {
        [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { $0 * pps >= 56 } ?? 1800
    }
    static func label(_ s: Double, digits: Int = 0) -> String {
        let unit = pow(10, Double(digits)), all = Int((max(0, s) * unit).rounded()), u = Int(unit)
        let head = String(format: "%d:%02d", all / u / 60, all / u % 60)
        return digits == 0 ? head : head + String(format: ".%0\(digits)d", all % u)
    }
    /// Where a clip lands when its middle is let go at `middle`: the number of other clips whose middle it has passed.
    /// `others` are (start, length) of the other clips on the timeline as drawn, the dragged clip still in place.
    static func slot(_ middle: Double, others: [(start: Double, length: Double)]) -> Int {
        others.filter { middle > $0.start + $0.length / 2 }.count
    }
}

struct VideoTimeline: View {
    @ObservedObject var p: VideoProject
    @Binding var selected: UUID?
    @State private var zoom = 1.0
    @State private var pinchFrom: Double?
    /// The clip being dragged, by which part, and how far in points; the cut itself changes when it is let go.
    @State private var drag: (uid: UUID, part: Part, dx: Double)?
    enum Part { case body, start, end }

    private let clipHeight = 56.0

    var body: some View {
        let rows = p.soundRows()
        HStack(alignment: .bottom, spacing: 6) {
            GeometryReader { g in
                let pps = TimelineMath.scale(total: p.total, width: g.size.width - 16, zoom: zoom)
                let width = p.total * pps
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 3) {
                            ruler(pps, width)
                            clips(pps)
                            if !p.subtitleLines.isEmpty { SubtitleTimelineRow(p: p, pps: pps) }
                            if !p.overlays.isEmpty { LookOverlayRow(p: p, pps: pps, selected: $selected) }
                            ForEach(rows) { r in sound(r, pps) }
                        }
                        .frame(width: width, alignment: .topLeading)
                        .overlay(alignment: .topLeading) { Playhead(clock: p.clock, player: p.player, pps: pps, follow: zoom > 1, scroller: scroller) }
                        .padding(.horizontal, 8)
                    }
                    .onChange(of: zoom) { scroller.scrollTo(Playhead.anchor, anchor: .center) }
                }
                .gesture(MagnifyGesture()
                    .onChanged { m in let from = pinchFrom ?? zoom; pinchFrom = from; zoom = min(20, max(1, from * m.magnification)) }
                    .onEnded { _ in pinchFrom = nil })
            }
            Slider(value: $zoom, in: 1...20) { Text(L("Zoom", "Zoom")) } minimumValueLabel: { Image(systemName: "minus.magnifyingglass") } maximumValueLabel: { Image(systemName: "plus.magnifyingglass") }
                .labelsHidden().controlSize(.mini).frame(width: 110).help(L("Zoom of the timeline (or pinch on it)", "Zoom der Timeline (oder darauf aufziehen)"))
        }
        .frame(height: 18 + 3 + clipHeight + Double(rows.count + (p.overlays.isEmpty ? 0 : 1) + (p.subtitleLines.isEmpty ? 0 : 1)) * 19 + 16)
    }

    // MARK: Ruler

    private func ruler(_ pps: Double, _ width: Double) -> some View {
        let step = TimelineMath.tick(pps)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.primary.opacity(0.06))
            ForEach(0..<max(1, Int((p.total / step).rounded(.up))), id: \.self) { i in
                HStack(spacing: 3) {
                    Rectangle().fill(.secondary).frame(width: 1, height: 18)
                    Text(TimelineMath.label(Double(i) * step, digits: step < 0.5 ? 2 : step < 1 ? 1 : 0)).font(.caption2).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                .offset(x: Double(i) * step * pps)
            }
        }
        .frame(width: width, height: 18, alignment: .topLeading).clipped().contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in p.player.pause(); p.clock.scrub(to: snapped(min(max(0, v.location.x / pps), p.total), pps)) })
        .accessibilityHidden(true)   // the clips are buttons, and the keys move the playhead
        .overlay(alignment: .topLeading) { RangeMark(p: p, pps: pps) }
        .overlay(alignment: .topLeading) { ForEach(p.markers) { m in MarkerFlag(p: p, marker: m).offset(x: m.at * pps - 6) } }
    }

    /// To the start of a clip or a marker when it is a few points away; ⌘ held turns that off.
    private func snapped(_ t: Double, _ pps: Double) -> Double {
        if NSEvent.modifierFlags.contains(.command) { return t }
        return CutMath.snap(t, to: Array(p.starts().values) + [p.total] + p.markers.map(\.at), within: 5 / pps)
    }
    /// How far an edge goes: to the playhead or a marker when it comes close.
    private func edgeBy(_ c: VideoCut, _ part: Part, _ dx: Double, _ pps: Double) -> Double {
        if NSEvent.modifierFlags.contains(.command) { return dx / pps }
        let from = (p.starts()[c.uid] ?? 0) + (part == .end ? c.length : 0)
        return CutMath.snap(from + dx / pps, to: [p.clock.now] + p.markers.map(\.at), within: 5 / pps) - from
    }

    // MARK: Clips

    private func clips(_ pps: Double) -> some View {
        let st = p.starts(), all = p.cuts.filter(\.primary)
        return ZStack(alignment: .topLeading) {
            ForEach(all) { c in
                let start = st[c.uid] ?? 0
                let mine = drag?.uid == c.uid ? drag : nil
                let to = mine.flatMap { d in d.part == .body ? nil : p.trimmed(c, start: d.part == .start, by: edgeBy(c, d.part, d.dx, pps)) }
                let length = to.map { ($0.outS - $0.inS) / c.speed } ?? c.length
                let x = mine?.part == .body ? start * pps + (mine?.dx ?? 0) : mine?.part == .start ? (start + c.length - length) * pps : start * pps
                clip(c, start: start, length: length, pps: pps)
                    .offset(x: x)
                    .opacity(mine?.part == .body ? 0.75 : 1).zIndex(mine == nil ? 0 : 1)
            }
            if let d = drag, d.part == .body, let c = all.first(where: { $0.uid == d.uid }) {
                let others = all.filter { $0.uid != d.uid }.map { (start: st[$0.uid] ?? 0, length: $0.length) }
                let n = TimelineMath.slot((st[d.uid] ?? 0) + c.length / 2 + d.dx / pps, others: others)
                let own = all.firstIndex { $0.uid == d.uid } ?? 0
                // The gap the clip goes into, on the timeline as it is drawn now (the clip still counted in).
                let at = all.prefix(n < own ? n : n + 1).reduce(0) { $0 + $1.length }
                if n != own { Rectangle().fill(.yellow).frame(width: 3, height: clipHeight).offset(x: at * pps - 1.5).zIndex(2) }
            }
        }
        .frame(height: clipHeight, alignment: .topLeading)
    }

    private func clip(_ c: VideoCut, start: Double, length: Double, pps: Double) -> some View {
        let on = c.uid == selected || p.chosen(selected).contains(c.uid), width = max(2, length * pps - 1)
        return ClipPictures(file: p.files[c.source], cut: c, width: max(2, c.length * pps - 1))
            .overlay(alignment: .bottom) { WaveView(file: p.files[c.source].flatMap { VideoProject.isStill($0) ? nil : $0 }, from: c.inS, to: c.outS).frame(height: 18).padding(.bottom, 13) }
            .frame(width: width, height: clipHeight, alignment: .leading)
            .background(Color.accentColor.opacity(0.35))
            .overlay(alignment: .bottomLeading) {
                Text(c.id + "  " + String(format: "%.1f s", length)).font(.caption2).lineLimit(1).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.55))
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? Color.accentColor : .black.opacity(0.4), lineWidth: on ? 3 : 1))
            .contentShape(Rectangle())
            .onTapGesture { at in p.click(c.uid, lead: &selected); p.clock.scrub(to: start + min(max(0, at.x / pps), max(0, c.length - 0.01))) }
            .gesture(dragging(c, .body, pps))
            .overlay(alignment: .leading) { edge(c, .start, width, pps) }
            .overlay(alignment: .trailing) { edge(c, .end, width, pps) }
            .contextMenu {
                ClipActions(p: p, clip: c)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(c.id).accessibilityValue(String(format: "%.1f s", length))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selected = c.uid; p.clock.scrub(to: start) }
    }

    /// The grip at an end of a clip; narrower on a short clip, so its middle can still be taken.
    private func edge(_ c: VideoCut, _ part: Part, _ width: Double, _ pps: Double) -> some View {
        Rectangle().fill(c.uid == selected ? Color.accentColor : .white.opacity(0.001))
            .frame(width: min(8, width / 4)).contentShape(Rectangle())
            .pointerStyle(.frameResize(position: part == .start ? .leading : .trailing))
            .highPriorityGesture(dragging(c, part, pps))
    }

    /// Global coordinates: the clip moves under the pointer, its own would run along.
    private func dragging(_ c: VideoCut, _ part: Part, _ pps: Double) -> some Gesture {
        DragGesture(minimumDistance: part == .body ? 5 : 1, coordinateSpace: .global)
            .onChanged { v in
                if drag == nil { selected = c.uid; p.player.pause() }
                drag = (c.uid, part, v.translation.width)
            }
            .onEnded { v in
                drag = nil
                let by = v.translation.width / pps
                if part != .body { p.trim(c.uid, start: part == .start, by: edgeBy(c, part, v.translation.width, pps)); return }
                let all = p.cuts.filter(\.primary)
                p.move(c.uid, to: TimelineMath.slot((p.starts()[c.uid] ?? 0) + c.length / 2 + by, others: all.filter { $0.uid != c.uid }.map { (start: p.starts()[$0.uid] ?? 0, length: $0.length) }))
            }
    }

    // MARK: Narration and music

    private func sound(_ r: VideoProject.SoundRow, _ pps: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(r.parts.enumerated()), id: \.offset) { _, s in
                Text(s.name).font(.caption2).lineLimit(1).padding(.horizontal, 4)
                    .frame(width: max(2, s.length * pps - 1), height: 16, alignment: .leading)
                    .background(WaveView(file: s.file, from: 0, to: s.length).opacity(0.5))
                    .background((r.music ? Color.green : .orange).opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
                    .contextMenu { if !r.music { Button(L("Remove narration", "Sprecher entfernen"), role: .destructive) { p.removeNarration(file: s.file, at: s.start) } } }
                    .offset(x: s.start * pps)
            }
        }
        .frame(height: 16, alignment: .topLeading)
    }
}

/// The line at the current moment. While zoomed in, the timeline runs along with it.
private struct Playhead: View {
    static let anchor = "playhead"
    @ObservedObject var clock: PlayClock
    let player: AVPlayer
    let pps: Double
    let follow: Bool
    let scroller: ScrollViewProxy

    var body: some View {
        let x = max(0, clock.now * pps)
        VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9)).frame(width: 9, height: 9)
            Rectangle().frame(width: 1.5)
        }
        .foregroundStyle(.red).frame(width: 9).id(Self.anchor)
        .padding(.leading, x).offset(x: -4.5)
        .allowsHitTesting(false).accessibilityHidden(true)
        .onChange(of: clock.now) { if follow, player.rate != 0 { scroller.scrollTo(Self.anchor, anchor: .center) } }
    }
}

/// "0:03.12 / 0:15.70" beside the tools.
struct PlayTime: View {
    @ObservedObject var clock: PlayClock
    let total: Double
    var body: some View {
        Text(TimelineMath.label(clock.now, digits: 2) + " / " + TimelineMath.label(total, digits: 2)).monospacedDigit().foregroundStyle(.secondary)
    }
}

/// Pictures from the clip side by side, each from about its own moment.
private struct ClipPictures: View {
    let file: URL?
    let cut: VideoCut
    let width: Double
    @State private var shown: [CGImage?] = []
    @MainActor private static let kept: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 600; return c }()

    // At most 60 a clip: on a long one zoomed in they are drawn wider instead.
    private var count: Int { min(60, max(1, Int((width / 48).rounded(.up)))) }
    private var key: String { "\(file?.path ?? "")|\(cut.inS)|\(cut.outS)|\(count)" }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, img in
                Color.black.opacity(0.2).overlay { if let img { Image(decorative: img, scale: 1).resizable().scaledToFill() } }
                    .frame(width: width / Double(max(1, shown.count))).clipped()
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        guard let file else { shown = []; return }
        try? await Task.sleep(for: .milliseconds(150))   // the zoom slider passes many widths
        if Task.isCancelled { return }
        let n = count
        if VideoProject.isStill(file) {   // decoded off the main thread: a large photo takes a while
            let img = await Task.detached { [file] in
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 160]
                return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
            }.value
            shown = Array(repeating: img, count: n)
            return
        }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 200, height: 200)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var out = [CGImage?](repeating: nil, count: n)
        for i in 0..<n {
            if Task.isCancelled { return }
            let t = cut.inS + (Double(i) + 0.5) / Double(n) * (cut.outS - cut.inS)
            let k = "\(file.path)|\((t * 4).rounded())" as NSString
            if let img = Self.kept.object(forKey: k) { out[i] = img; continue }
            guard let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { continue }
            Self.kept.setObject(img, forKey: k)
            out[i] = img
        }
        if !Task.isCancelled { shown = out }
    }
}

/// Keys for the window it sits in. A monitor and not keyboard shortcuts: those would take ← → and space from the number fields.
struct EditorKeys: NSViewRepresentable {
    let window: (NSWindow?) -> Void
    /// True when the key was used.
    let act: (NSEvent) -> Bool

    final class Catcher: NSView {
        var act: ((NSEvent) -> Bool)?
        var moved: ((NSWindow?) -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            moved?(window)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let w = self.window, e.window === w, w.attachedSheet == nil, !(w.firstResponder is NSText),
                      e.modifierFlags.isDisjoint(with: [.control, .option]),
                      // With keyboard navigation a focused slider takes ← and →, not the playhead.
                      !([123, 124].contains(e.keyCode) && NSApp.isFullKeyboardAccessEnabled && w.firstResponder is NSSlider) else { return e }
                return self.act?(e) == true ? nil : e
            }
        }
    }
    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.act = act; v.moved = window; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.act = act }
}
