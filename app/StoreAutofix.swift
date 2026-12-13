// Deploy Center — the autofix chip of a row: the newest hand-over and its state. Moved out of Store.swift to keep it
// under its line ceiling (scripts/check-size.sh).

import Foundation

extension Store {
    /// The newest hand-over of a project, dismissed or not.
    func newestFire(for i: Item) -> AutofixReport.Fire? {
        (fireIndex[i.name] ?? []).filter { ($0.platform?.lowercased() ?? i.platform.cli) == i.platform.cli }.max { $0.at < $1.at }
    }

    /// The newest hand-over behind the row's chip (nil when dismissed): its time, error and PR.
    func autofixFire(_ i: Item) -> AutofixReport.Fire? {
        guard autofix != nil else { return nil }
        let newest = newestFire(for: i)
        if let f = newest, dismissedFires.contains(Self.fireKey(i, f)) { return nil }
        return newest
    }

    func autofixState(_ i: Item) -> RowAutofix? {
        guard autofix != nil else { return nil }
        let newest = newestFire(for: i)
        if let f = newest, dismissedFires.contains(Self.fireKey(i, f)) { return nil }
        return RowAutofix.of(i, newest)
    }
}
