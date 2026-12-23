// Deploy Center — The small history of the "Mac load" widget: three hours of perf/history.jsonl in steps of ten minutes,
// each with the worst level and the highest load per core. Logic only (tests/app/mac-load-widget.swift). A step without
// a reading (the Mac slept, the agent was off) stays empty, never 0.

import Foundation

enum MacLoadHistory {
    typealias Step = DeploySnapshot.Today.Mac.Step
    /// Ten minutes a step, 18 steps: the widget is written again for it six times an hour, not every minute.
    static let seconds = 600
    static let count = 18

    /// The end of the newest finished step. The agent writes a minute's line up to a minute late, so a step counts as
    /// finished 90 seconds after its end.
    static func end(_ now: Date) -> Int {
        let t = Int(now.timeIntervalSince1970) - 90
        return t - t % seconds
    }

    /// The steps, oldest first; empty when none has a reading.
    static func steps(_ points: [PerfHistoryPoint], now: Date) -> [Step] {
        let to = end(now), from = to - count * seconds
        let by = Dictionary(grouping: points.filter { $0.t >= from && $0.t < to }) { ($0.t - from) / seconds }
        guard !by.isEmpty else { return [] }
        return (0..<count).map { i in
            let p = by[i] ?? []
            let level = ["red", "yellow", "green"].first { l in p.contains { $0.lvl == l } }
            return Step(level: level, load: p.compactMap(\.peakLoad).max().map { ($0 * 10).rounded() / 10 })
        }
    }

    /// Load and temperature move with every reading, and each change writes the snapshot and reloads the widget. They
    /// keep their last value until they moved by 0.3 per core or 3 °C, or until something else of the Mac changed.
    static func calmed(_ new: DeploySnapshot.Today.Mac?, last: DeploySnapshot.Today.Mac?) -> DeploySnapshot.Today.Mac? {
        guard let new, let last else { return new }
        var held = new
        held.loadPerCore = last.loadPerCore; held.celsius = last.celsius
        guard held == last, (new.loadPerCore == nil) == (last.loadPerCore == nil), (new.celsius == nil) == (last.celsius == nil),
              abs((new.loadPerCore ?? 0) - (last.loadPerCore ?? 0)) < 0.25, abs((new.celsius ?? 0) - (last.celsius ?? 0)) < 3 else { return new }
        return held
    }
}
