// Deploy Center — back after a break: what was deployed while the screen was locked, and what waits now, as one note.
// Follows the notification switch, quiet hours and the Focus filter (Notify.remind). It starts nothing.

import AppKit

@MainActor final class AwayWatch {
    static let shared = AwayWatch()
    /// A break shorter than this says nothing.
    nonisolated static let minimum: TimeInterval = 30 * 60
    private var lockedAt: Date?
    private var started = false

    func start(_ store: Store) {
        guard !started else { return }
        started = true
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lockedAt = Date() }
        }
        center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self, weak store] _ in
            MainActor.assumeIsolated {
                guard let self, let since = self.lockedAt, Date().timeIntervalSince(since) >= Self.minimum else { self?.lockedAt = nil; return }
                self.lockedAt = nil
                Task { @MainActor in
                    let done = await Task.detached { Journal.load(limit: .max).filter { $0.at >= since } }.value
                    guard let store, let text = Self.text(JournalStats.summaryLine(done), waiting: store.waiting.projects) else { return }
                    Notify.remind(L("While you were away", "Während du weg warst"), text, id: "away-summary")
                }
            }
        }
    }

    /// nil when nothing was deployed meanwhile: what only waits is no news.
    nonisolated static func text(_ done: String?, waiting: Int) -> String? {
        guard let done else { return nil }
        guard waiting > 0 else { return done }
        return done + " · " + (waiting == 1 ? L("1 project waits", "1 Projekt wartet") : L("\(waiting) projects wait", "\(waiting) Projekte warten"))
    }
}
