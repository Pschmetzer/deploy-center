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
        guard var f = newest else { return nil }
        f.routineBroken = autofix?.routineBroken == true; f.routineLastPRAt = autofix?.health?.lastPRAt
        return f
    }

    func autofixState(_ i: Item) -> RowAutofix? {
        guard autofix != nil else { return nil }
        let newest = newestFire(for: i)
        if let f = newest, dismissedFires.contains(Self.fireKey(i, f)) { return nil }
        let state = RowAutofix.of(i, newest)
        // The routine's newest sessions all ended without a PR: not "Claude is fixing it", but a warning to look.
        if autofix?.routineBroken == true, newest?.isLocal != true, case .fixing(let u)? = state { return .noPR(session: u) }
        return state
    }

    /// A fix PR is open for the row (the chip says "Fix PR #n open").
    func hasOpenFixPR(_ i: Item) -> Bool {
        if case .prOpen? = autofixState(i) { return true }
        return false
    }

    /// "Waiting first": the `n` pinned rows, then the rows with an open fix PR (by name), then the rest; each
    /// part is clustered by repo on its own, so clustering cannot pull a row across the block's edges.
    func fixPRLifted(_ list: [Item], after n: Int) -> [Item] {
        let tail = Array(list.dropFirst(n))
        let fix = tail.filter { hasOpenFixPR($0) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return RepoGroup.cluster(Array(list.prefix(n))) + fix + RepoGroup.cluster(tail.filter { !hasOpenFixPR($0) })
    }

    /// Projects the search would find on a platform whose tab is switched off: an empty result is then not "nothing".
    /// Same rule as the main list (query operators, note, "Changed only"), on the rows kept when the platform went off.
    func offTabMatches(_ q: SearchQuery, onlyChanged: Bool) -> Int {
        let rows = Platform.allCases.filter { !isEnabled($0) }.flatMap { offTabRows[$0] ?? [] }.filter { !isHidden($0) }
        return rows.filter { (!onlyChanged || ($0.hasNewCommits && $0.deployable)) && SearchFilter.matches($0, q, note: note($0)) }.count
    }
}
