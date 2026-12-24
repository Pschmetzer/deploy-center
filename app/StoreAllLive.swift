// Deploy Center — the close of a run: says when nothing waits to go live any more.

import Foundation

@MainActor
extension Store {
    /// Called after a run's reload, with the run's jobs.
    func sayIfAllLive(_ jobs: [Job]) {
        guard Self.closesBacklog(wentLive: jobs.contains { !$0.preview && $0.sha == nil && $0.item.hasNewCommits },
                                 waiting: waiting.projects, failed: failedCount(), doubt: liveDoubt()) else { return }
        say(L("Everything merged is live", "Alles Gemergte ist live"), L("Nothing waits any more.", "Nichts wartet mehr."), ok: true)
    }

    /// Only for a run that put waiting commits live, and only when every list was read and shows nothing left. Pure.
    nonisolated static func closesBacklog(wentLive: Bool, waiting: Int, failed: Int, doubt: String?) -> Bool {
        wentLive && waiting == 0 && failed == 0 && doubt == nil
    }
}
