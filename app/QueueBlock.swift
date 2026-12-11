// Deploy Center — Which backend a queued frontend waits for (the queue's rule), and the row's
// "Show backend" that jumps to it (IDEEN-17 5).

import Foundation

enum QueueBlock {
    /// The Render service of the same repo that a Vercel frontend waits for, while it is queued or
    /// building, or failed in this run of the queue (`batch`). `queued`: the keys (`Store.key`) in the queue.
    static func backend(for item: Item, preview: Bool, renders: [Item], queued: Set<String>, batch: Set<String>) -> Item? {
        guard item.platform == .vercel, !preview, let repo = item.repo else { return nil }
        return renders.first { b in
            guard b.repo == repo else { return false }
            // A cron job, a worker or a static site is independent: the frontend does not wait for it.
            if let k = b.kind, !["web_service", "private_service"].contains(k) { return false }
            if b.state.isActive || queued.contains("\(b.platform.cli)/\(b.id)") { return true }
            if case .failed = b.state, batch.contains(b.id) { return true }
            return false
        }
    }

    /// The link's title on the waiting row.
    static func showTitle(_ backend: Item) -> String {
        L("Show \(Demo.mask(backend.name)) first", "\(Demo.mask(backend.name)) zuerst zeigen")
    }
}
