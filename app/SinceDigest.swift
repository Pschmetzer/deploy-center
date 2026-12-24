// Deploy Center — "Since yesterday 18:04: 4 deploys went live, 1 failed (api)": one toast when you come back to the app
// after a long break, from the journal (the same counts as `deploys since`, lib/x-since.sh). Nothing when nothing
// happened; no notification, no sound.

import AppKit

enum SinceDigest {
    static let key = "sinceLastActive"
    /// Shorter breaks say nothing: the rows already show what changed.
    static let gap: TimeInterval = 8 * 3600

    struct Counts: Equatable {
        var live = 0, failed = 0, rollbacks = 0
        var failedNames: [String] = []
        var isEmpty: Bool { live + failed + rollbacks == 0 }
    }

    /// What ended between `since` and `now`. Pure.
    static func counts(_ entries: [JournalEntry], since: Date, now: Date) -> Counts {
        var c = Counts()
        for e in entries where !e.isHousekeeping && e.at > since && e.at <= now {
            switch e.result {
            case "live": c.live += 1
            case "failed": c.failed += 1; if !c.failedNames.contains(e.name) { c.failedNames.append(e.name) }
            case "rollback": c.rollbacks += 1
            default: break
            }
        }
        return c
    }

    /// The toast's text; nil when nothing happened. Pure.
    static func text(_ c: Counts, since: Date, now: Date = Date()) -> String? {
        guard !c.isEmpty else { return nil }
        let f = DateFormatter(); f.locale = uiLocale; f.setLocalizedDateFormatFromTemplate("EEE HH:mm")
        var parts: [String] = []
        if c.live > 0 { parts.append(c.live == 1 ? L("1 deploy went live", "1 Deploy ging live") : L("\(c.live) deploys went live", "\(c.live) Deploys gingen live")) }
        if c.failed > 0 {
            let names = c.failedNames.prefix(3).map { Demo.mask($0) }.joined(separator: ", ")
            parts.append(L("\(c.failed) failed (\(names))", "\(c.failed) fehlgeschlagen (\(names))"))
        }
        if c.rollbacks > 0 { parts.append(c.rollbacks == 1 ? L("1 rollback", "1 Rollback") : L("\(c.rollbacks) rollbacks", "\(c.rollbacks) Rollbacks")) }
        return L("Since \(f.string(from: since)): ", "Seit \(f.string(from: since)): ") + parts.joined(separator: ", ")
    }

    /// Whether the break was long enough to say something. Pure.
    static func due(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return false }
        return now.timeIntervalSince(last) >= gap
    }

    /// Watches the app going to the background and coming back; called once by the store.
    @MainActor static func install(_ store: Store) {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.set(Date(), forKey: key)
        }
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak store] _ in
            let last = UserDefaults.standard.object(forKey: key) as? Date
            UserDefaults.standard.set(Date(), forKey: key)
            guard let last, due(last: last) else { return }
            Task { @MainActor in
                let now = Date()
                let c = await Task.detached(priority: .utility) { counts(Journal.load(limit: 5000), since: last, now: now) }.value
                if let t = text(c, since: last, now: now) { store?.show(Store.Toast(text: t, ok: c.failed == 0)) }
            }
        }
    }
}
