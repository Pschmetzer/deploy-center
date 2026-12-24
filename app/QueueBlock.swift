// Deploy Center — Which backend a queued frontend waits for (the queue's rule), and the row's
// "Show backend" that jumps to it (IDEEN-17 5).

import Foundation

enum QueueBlock {
    /// The Render service of the same repo that a Vercel frontend waits for, while it is queued or
    /// building, or failed in this run of the queue (`batch`). `queued`: the keys (`Store.key`) in the queue.
    static func backend(for item: Item, preview: Bool, renders: [Item], queued: Set<String>, batch: Set<String>, first: Item? = nil) -> Item? {
        guard !preview, let repo = item.repo else { return nil }
        // The person's "first" project of this repo replaces the usual order: the others wait for it.
        if let first, let r = first.repo, RepoGroup.key(r) == RepoGroup.key(repo) {
            let k = "\(first.platform.cli)/\(first.id)"
            if k == "\(item.platform.cli)/\(item.id)" { return nil }
            if first.state.isActive || queued.contains(k) { return first }
            if case .failed = first.state, batch.contains(first.id) { return first }
            return nil
        }
        guard item.platform == .vercel else { return nil }
        return renders.first { b in
            guard let r = b.repo, RepoGroup.key(r) == RepoGroup.key(repo) else { return false }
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

/// "Deploy this one first" per repo (instead of backend before frontend). It only orders what is queued.
enum QueueFirst {
    static let key = "queueFirst"
    static func all(_ d: UserDefaults = .standard) -> [String: String] { (d.dictionary(forKey: key) as? [String: String]) ?? [:] }
    static func isFirst(_ i: Item, _ d: UserDefaults = .standard) -> Bool {
        guard let r = i.repo else { return false }
        return all(d)[RepoGroup.key(r)] == "\(i.platform.cli)/\(i.id)"
    }
    static func toggle(_ i: Item, _ d: UserDefaults = .standard) {
        guard let r = i.repo else { return }
        var m = all(d)
        m[RepoGroup.key(r)] = isFirst(i, d) ? nil : "\(i.platform.cli)/\(i.id)"
        d.set(m, forKey: key)
    }
    static func item(for i: Item, in items: [Item]) -> Item? {
        guard let r = i.repo, let k = all()[RepoGroup.key(r)] else { return nil }
        return items.first { "\($0.platform.cli)/\($0.id)" == k }
    }
}
