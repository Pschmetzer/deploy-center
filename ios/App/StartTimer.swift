// Deploy Center for iPhone — How long the start takes until the list stands, from the cache: an os signpost
// (Instruments, "launch") and the last value in the log. Target: under 400 ms. Measures only; sends nothing anywhere.

import Foundation
import os

enum StartTimer {
    static let target: TimeInterval = 0.4
    private static let signposter = OSSignposter(subsystem: "app.deploycenter.ios", category: "launch")
    nonisolated(unsafe) private static var started: ContinuousClock.Instant?
    nonisolated(unsafe) private static var state: OSSignpostIntervalState?

    /// The start, as early as the app delegate runs.
    static func begin() {
        started = .now
        state = signposter.beginInterval("launch-to-list")
    }
    /// The first time the list is on screen; later calls do nothing.
    static func listShown() {
        guard let s = started, let st = state else { return }
        started = nil; state = nil
        signposter.endInterval("launch-to-list", st)
        let d = s.duration(to: .now), sec = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        let line = verdict(sec)
        Logger(subsystem: "app.deploycenter.ios", category: "launch").notice("\(line, privacy: .public)")
    }
    static func verdict(_ seconds: TimeInterval) -> String {
        "list after \(Int((seconds * 1000).rounded())) ms" + (seconds <= target ? "" : " (over \(Int(target * 1000)) ms)")
    }
}
