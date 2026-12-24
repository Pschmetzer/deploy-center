// Deploy Center — Which project a link shows, the PR history of the last 30 days, the name of a state.

import Foundation

extension Store {
    func recordHistory() {
        let day = localDay()
        var next = history
        next[day] = max(next[day] ?? 0, waiting.prs)
        let keep = Set(next.keys.sorted().suffix(30))
        next = next.filter { keep.contains($0.key) }
        // Written only when something changed: a refresh every minute would rewrite the same numbers.
        guard next != history else { return }
        history = next
        UserDefaults.standard.set(history, forKey: "waitingHistory")
    }

    /// One project to show: `key` (`Store.key`) when it is known, else every project of that name.
    struct ShowRequest: Equatable { let name: String; let key: String? }
    /// What a link's `project=` value points at: `platform:name` or a bare name. A bare name on two
    /// platforms (or one not loaded yet) shows every project of that name. Nothing is ticked or started.
    nonisolated static func showRequest(_ value: String, items: [Item]) -> ShowRequest? {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { return nil }
        var name = v, platform: String?
        if let c = v.firstIndex(of: ":"), Platform.allCases.contains(where: { $0.cli == v[..<c].lowercased() }) {
            platform = v[..<c].lowercased(); name = String(v[v.index(after: c)...])
        }
        let hits = items.filter { $0.name == name && (platform == nil || $0.platform.cli == platform) }
        return ShowRequest(name: name, key: hits.count == 1 ? "\(hits[0].platform.cli)/\(hits[0].id)" : nil)   // = Store.key
    }
    /// A click on a notification can be what started the app: its project is not read yet. Waits for the row, then
    /// runs `then`; a row that never comes is said, not dropped in silence.
    func withRow(_ key: String, timeout: Double = 20, then: @escaping @MainActor (Item) -> Void) {
        if let i = item(key: key) { then(i); return }
        Task {
            let end = Date().addingTimeInterval(timeout)
            while Date() < end {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if let i = item(key: key) { then(i); return }
            }
            show(Toast(text: L("That project is not in the lists.", "Dieses Projekt ist nicht in den Listen."), ok: false))
        }
    }
    func show(_ i: Item) { pendingShow = ShowRequest(name: i.name, key: Self.key(i)) }

    /// States the app knows; any other is shown as the platform sent it, and logged once.
    static var knownStates: Set<String> { DeployState.known }
    static func stateName(_ s: String) -> String { DeployState.running(s) }
}
