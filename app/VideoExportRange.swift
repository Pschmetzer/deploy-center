// Deploy Center — the range of the video editor on screen: set at the playhead (I, O), marked on the timeline,
// with a row that clears it, limits the export to it and plays it in a loop. The rules are `ExportRange`.

import SwiftUI
import AVFoundation
import Combine

extension VideoProject {
    /// Sets one end of the range at the playhead.
    func mark(start: Bool) {
        let t = clock.now
        // A start at the very end, or an end at the very start, would mark nothing.
        guard start ? t <= total - ExportRange.shortest : t >= ExportRange.shortest else { return }
        if start { range.setStart(t) } else { range.setEnd(t) }
    }
    /// Before playing: a loop starts inside its range.
    func enterLoop() {
        guard range.loops, let m = range.marked(total: total), clock.now < m.start || clock.now >= m.end - 0.05 else { return }
        clock.scrub(to: m.start)
    }
}

/// The row under the tools while a range is set.
struct RangeTools: View {
    @ObservedObject var p: VideoProject

    var body: some View {
        if p.range.isSet {
            HStack {
                if let m = p.range.marked(total: p.total) {
                    Text(L("Range ", "Bereich ") + TimelineMath.label(m.start, digits: 2) + " – " + TimelineMath.label(m.end, digits: 2)).monospacedDigit()
                } else {
                    Text(L("The range is behind the end of the cut.", "Der Bereich liegt hinter dem Ende des Schnitts.")).foregroundStyle(.red)
                }
                Toggle(L("Export only this", "Nur das exportieren"), isOn: $p.range.limitsExport)
                Toggle(L("Play in a loop", "In Schleife abspielen"), isOn: $p.range.loops)
                Button(L("Clear range", "Bereich löschen")) { p.range = ExportRange() }
                Spacer()
            }
            .font(.callout)
            // The next turn of the run loop: the clock is still being set while it publishes.
            .onReceive(p.clock.$now.receive(on: RunLoop.main)) { now in
                guard p.range.loops, p.player.rate > 0, let m = p.range.marked(total: p.total), now >= m.end - 0.02 else { return }
                p.clock.scrub(to: m.start)
            }
            // A range that ends with the cut: the player stops there by itself.
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification).receive(on: RunLoop.main)) { n in
                guard p.range.loops, (n.object as? AVPlayerItem) === p.player.currentItem, let m = p.range.marked(total: p.total) else { return }
                p.clock.scrub(to: m.start)
                p.player.play()
            }
        }
    }
}

/// The range on the timeline, behind the playhead.
struct RangeMark: View {
    let range: ExportRange
    let total: Double
    let pps: Double

    var body: some View {
        if let m = range.marked(total: total) {
            Rectangle().fill(.yellow.opacity(0.18))
                .overlay(alignment: .leading) { Rectangle().fill(.yellow).frame(width: 2) }
                .overlay(alignment: .trailing) { Rectangle().fill(.yellow).frame(width: 2) }
                .frame(width: max(2, (m.end - m.start) * pps))
                .padding(.leading, m.start * pps)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
