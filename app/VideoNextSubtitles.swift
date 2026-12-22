// Deploy Center — the subtitles as a row of the video editor's timeline (VideoTimeline.swift): click a line to go
// there and to it in the speech panel, drag it or its ends to move and trim it.

import SwiftUI

/// Which line the speech panel (VideoSpeechViews.swift) is to open at.
@MainActor final class SubtitleJump: ObservableObject {
    static let shared = SubtitleJump()
    struct Wish: Equatable { let project: ObjectIdentifier; let row: String }
    @Published var wish: Wish?
}

extension ShownLine {
    /// The id of this line's row in the speech panel.
    var row: String { "\(key)|\(text)|\(start)|\(end)" }
}

enum SubtitleDrag {
    enum Part { case body, start, end }
    /// New start and end of a line dragged by `dx` seconds. It stays within the clips that say it, `from` to `to`.
    static func times(_ start: Double, _ end: Double, _ part: Part, by dx: Double, from: Double, to: Double) -> (start: Double, end: Double) {
        switch part {
        case .body:
            let d = min(max(dx, min(0, from - start)), max(0, to - end))
            return (start + d, end + d)
        case .start: return (min(max(from, start + dx), end - 0.1), end)
        case .end: return (start, max(min(to, end + dx), start + 0.1))
        }
    }
}

struct SubtitleTimelineRow: View {
    @ObservedObject var p: VideoProject
    let pps: Double
    /// The line being dragged; the cut changes when it is let go.
    @State private var drag: (key: String, part: SubtitleDrag.Part, dx: Double)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(p.shownSubtitles, id: \.key) { s in line(s) }
        }
        .frame(height: 16, alignment: .topLeading)
    }

    private func times(_ s: ShownLine, _ part: SubtitleDrag.Part, _ dx: Double) -> (start: Double, end: Double) {
        SubtitleDrag.times(s.start, s.end, part, by: dx / pps, from: s.first.start, to: s.last.start + s.last.length)
    }

    private func said(_ s: ShownLine) -> String { TimelineMath.label(s.start, digits: 1) + " – " + TimelineMath.label(s.end, digits: 1) }

    private func line(_ s: ShownLine) -> some View {
        let t = drag.flatMap { $0.key == s.key ? times(s, $0.part, $0.dx) : nil } ?? (start: s.start, end: s.end)
        let width = max(2, (t.end - t.start) * pps - 1)
        return Text(s.text).font(.caption2).lineLimit(1).padding(.horizontal, 4)
            .frame(width: width, height: 16, alignment: .leading)
            .background(Color.purple.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .contentShape(Rectangle())
            .onTapGesture { go(s) }
            .gesture(dragging(s, .body))
            .overlay(alignment: .leading) { edge(s, .start, width) }
            .overlay(alignment: .trailing) { edge(s, .end, width) }
            .help(s.text)
            .offset(x: t.start * pps)
            .accessibilityElement(children: .ignore).accessibilityLabel(L("Subtitle: ", "Untertitel: ") + s.text)
            .accessibilityValue(said(s))
            .accessibilityAddTraits(.isButton).accessibilityAction { go(s) }
    }

    private func go(_ s: ShownLine) {
        p.player.pause(); p.clock.scrub(to: s.start)
        SubtitleJump.shared.wish = .init(project: ObjectIdentifier(p), row: s.row)
    }

    private func edge(_ s: ShownLine, _ part: SubtitleDrag.Part, _ width: Double) -> some View {
        Color.white.opacity(0.001).frame(width: min(6, width / 4)).contentShape(Rectangle())
            .pointerStyle(.frameResize(position: part == .start ? .leading : .trailing))
            .highPriorityGesture(dragging(s, part))
    }

    private func dragging(_ s: ShownLine, _ part: SubtitleDrag.Part) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { v in p.player.pause(); drag = (s.key, part, v.translation.width) }
            .onEnded { v in
                drag = nil
                let t = times(s, part, v.translation.width)
                p.setSubtitleTimes(s, start: t.start, end: t.end)
            }
    }
}
