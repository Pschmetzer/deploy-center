// Deploy Center for iPhone — A time budget around work that may hang (the background refresh), testable without UIKit.

import Foundation

/// What `body` answers, or nil when `budget` ran out first; `body` is cancelled then and waited for.
func withBudget(_ budget: Duration, _ body: @escaping @Sendable () async -> Bool) async -> Bool? {
    await withTaskGroup(of: Bool?.self) { g in
        g.addTask { await body() }
        g.addTask { try? await Task.sleep(for: budget); return nil }
        let first = await g.next() ?? nil
        g.cancelAll()
        return first
    }
}
