// Deploy Center — what keeping awake watches besides the clock (KeepAwake.swift): Claude sessions at work.

import Foundation

extension KeepAwake {
    /// Since when no session has worked, and whether that ends the session (five minutes). A list that could not be
    /// read (`working` nil) counts as working.
    nonisolated static func quiet(since: Date?, working: Bool?, now: Date) -> (since: Date?, over: Bool) {
        guard working == false else { return (nil, false) }
        let from = since ?? now
        return (from, now.timeIntervalSince(from) >= 300)
    }
}
