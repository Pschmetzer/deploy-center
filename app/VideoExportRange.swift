// Deploy Center — a range in the video editor's cut (I and O at the playhead): shown on the ruler, what an export
// can be limited to, and what playing can loop in.

import SwiftUI
import AVFoundation

/// Not part of the file: a range is for now.
struct CutRange: Equatable {
    var start: Double?, end: Double?
    var loop = false
    var only = true

    /// Sets one end; an end that would lie on the wrong side of it goes.
    mutating func mark(_ t: Double, start isStart: Bool) {
        if isStart { start = t; if let e = end, e <= t + 0.1 { end = nil } }
        else { end = t; if let s = start, s >= t - 0.1 { start = nil } }
    }
    /// Within a cut of `total` seconds; nil when none is set, or nothing of it is left.
    func span(_ total: Double) -> ClosedRange<Double>? {
        guard start != nil || end != nil else { return nil }
        let a = max(0, start ?? 0), b = min(total, end ?? total)
        return b - a >= 0.1 ? a...b : nil
    }
}

extension VideoProject {
    var span: ClosedRange<Double>? { range.span(total) }
    /// What an export is limited to; nil is the whole cut.
    var exportSpan: ClosedRange<Double>? { range.only ? span : nil }
    var exportLength: Double { exportSpan.map { $0.upperBound - $0.lowerBound } ?? total }
    var loopSpan: ClosedRange<Double>? { range.loop && total > 0 ? span ?? 0...total : nil }
    func mark(start: Bool) { range.mark(min(max(0, clock.now), total), start: start) }

    /// Back to the start of the loop once playing runs past its end.
    func loopStep(at t: Double) {
        if player.rate > 0, let s = loopSpan, t >= s.upperBound - 0.04 { clock.scrub(to: s.lowerBound) }
    }
}

/// Beside the tools: set, loop and clear.
struct RangeControls: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        Menu(p.span.map { TimelineMath.label($0.lowerBound) + "–" + TimelineMath.label($0.upperBound) } ?? L("Range", "Bereich")) {
            Button(L("Start at the playhead (I)", "Anfang am Abspielkopf (I)")) { p.mark(start: true) }
            Button(L("End at the playhead (O)", "Ende am Abspielkopf (O)")) { p.mark(start: false) }
            Toggle(L("Play in a loop", "In Schleife abspielen"), isOn: $p.range.loop)
        }
        .fixedSize()
        // The end of the cut stops the player before the loop sees it.
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { n in
            guard let s = p.loopSpan, n.object as? AVPlayerItem === p.player.currentItem else { return }
            p.clock.scrub(to: s.lowerBound); p.player.play()
        }
        if p.range.start != nil || p.range.end != nil {
            Button { p.range.start = nil; p.range.end = nil } label: { Image(systemName: "xmark.circle") }
                .accessibilityLabel(L("Clear the range", "Bereich löschen")).help(L("Clear the range", "Bereich löschen"))
        }
    }
}

/// The range on the ruler.
struct RangeMark: View {
    @ObservedObject var p: VideoProject
    let pps: Double
    var body: some View {
        if let s = p.span {
            Rectangle().fill(.yellow.opacity(0.3))
                .frame(width: (s.upperBound - s.lowerBound) * pps, height: 18)
                .offset(x: s.lowerBound * pps).allowsHitTesting(false)
        }
    }
}
