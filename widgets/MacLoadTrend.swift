// Deploy Center — The load of the last half hour as a small line, for the "Mac load" widget. A gap in the readings is a
// gap in the line. Hidden from VoiceOver: the widget's own sentence says the highest value.

#if os(macOS)
import SwiftUI
import WidgetKit

struct MacLoadTrend: View {
    let values: [Double?]
    let color: Color

    var body: some View {
        GeometryReader { g in
            let top = MacTrend.top(values), last = max(1, values.count - 1)
            let place: (Int) -> CGPoint = { i in
                CGPoint(x: 1 + (g.size.width - 2) * CGFloat(i) / CGFloat(last), y: 1 + (g.size.height - 2) * (1 - CGFloat((values[i] ?? 0) / top)))
            }
            // Load 1 per core: above it more waits than the Mac can run at once.
            Path { p in
                let y = 1 + (g.size.height - 2) * (1 - CGFloat(1 / top))
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
            }
            .stroke(.quaternary, style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
            Path { p in
                for line in MacTrend.lines(values) {
                    guard let first = line.first else { continue }
                    p.move(to: place(first))
                    // A reading alone: a dot (a line of no length with round ends).
                    if line.count == 1 { p.addLine(to: place(first)) }
                    for i in line.dropFirst() { p.addLine(to: place(i)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}
#endif
