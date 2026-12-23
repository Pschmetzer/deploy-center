// Deploy Center — The small load history of the "Mac load" widget and the shape of each level. Foundation only; the app
// fills the values (app/Today.swift), the widget draws them (widgets/MacLoadTrend.swift). Tests: tests/app/mac-load-widget.swift.

import Foundation

enum MacTrend {
    /// Half an hour in ten steps, as the pill in the app shows it.
    static let minutes = 30
    static let step = 3

    /// The highest load of every step, oldest first. A step without a reading is nil, a gap, never 0. Nil when fewer than
    /// two steps have one: a single point is no history.
    static func steps(_ readings: [(t: Int, load: Double?)], now: Date) -> [Double?]? {
        let end = Int(now.timeIntervalSince1970), count = minutes / step
        var out = [Double?](repeating: nil, count: count)
        for r in readings {
            guard let v = r.load, v.isFinite, r.t <= end, r.t > end - minutes * 60 else { continue }
            let i = count - 1 - (end - r.t) / (step * 60)
            out[i] = max(out[i] ?? 0, v)
        }
        // One decimal is what the line can show; finer values would make every snapshot a new one.
        out = out.map { v in v.map { ($0 * 10).rounded() / 10 } }
        return out.compactMap { $0 }.count >= 2 ? out : nil
    }

    /// The indices that belong to one line: a gap ends it, a value alone between two gaps is a line of its own.
    static func lines(_ values: [Double?]) -> [[Int]] {
        var out: [[Int]] = [], open = false
        for (i, v) in values.enumerated() {
            guard v != nil else { open = false; continue }
            if open { out[out.count - 1].append(i) } else { out.append([i]); open = true }
        }
        return out
    }

    /// The top of the drawing: load 1 per core or the highest value, so a quiet Mac draws a flat line at the bottom.
    static func top(_ values: [Double?]) -> Double { max(1, values.compactMap { $0 }.max() ?? 0) }

    /// The level as a shape, the same as in the menu bar: circle, triangle, square, and a ring when there is no level.
    static func symbol(_ level: String?) -> String {
        switch level {
        case "green"?: return "circle.fill"
        case "yellow"?: return "triangle.fill"
        case "red"?: return "square.fill"
        default: return "circle"
        }
    }
}
