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

/// What <body> answers, or nil when <deadline> passes first; past it, <body> is not started at all.
@MainActor func answered<T: Sendable>(by deadline: Date, _ body: @escaping @MainActor @Sendable () async -> T) async -> T? {
    let left = deadline.timeIntervalSinceNow
    guard left > 0 else { return nil }
    return await withTaskGroup(of: T?.self) { g in
        g.addTask { await body() }
        g.addTask { try? await Task.sleep(for: .seconds(left)); return nil }
        let first = await g.next() ?? nil
        g.cancelAll()
        return first
    }
}

/// The list the person was last told about. A background load saves the new list before its news is posted: until
/// then the list from before stays beside it at <held>, so a run that is cut off tells it the next time.
struct UntoldList {
    let list: URL, held: URL
    /// Where to read the comparison from.
    var url: URL { FileManager.default.fileExists(atPath: held.path) ? held : list }
    /// Before a background load saves over <list>. The oldest list not yet told stays.
    func hold() { if !FileManager.default.fileExists(atPath: held.path) { try? FileManager.default.copyItem(at: list, to: held) } }
    /// The news is told, or the person has seen the list.
    func drop() { try? FileManager.default.removeItem(at: held) }
}
