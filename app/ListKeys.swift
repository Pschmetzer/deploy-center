// Deploy Center — The main list by keyboard (IDEEN-17 11): ↑/↓ move the highlighted row (the list's
// own selection, not the ticks), space ticks it, return opens its details, i a short look (commits, risk), ⌘L its build log, ⇧⌥⌘P pins it, ⌥⌘N opens its note, ⌥⌘O its site, ⌥⌘S copies its summary, ⌥⌘G opens its repo, ⇧⌥⌘K checks its site, ⌥⌘C copies its address, ⌥⌘E opens it in its own window, ⌥⌘U shows its waiting commits, ⌥⌘I copies its live commit, ⌥⌘A its repo address, ⌥⌘T opens its pages to check after deploy, ⌥⌘B its monthly budget, ⌥⌘X turns Critical on or off, ⇧⌥⌘D opens its dashboard, ⌥⌘V copies its waiting commits, ⌥⌘L the error of its failed deploy, ⌥⌘J its note, ⌥⌘Y its name; ⌥↓/⌥↑ jump
// between failed rows (FailedJump.swift), ⇧⌥↓/⇧⌥↑ between waiting ones. Nothing here deploys.

import Foundation

@MainActor
enum ListKeys {
    /// J / K (IDEEN-NACHTRAG 53): the key of the next / previous row among those shown; from no row (or a
    /// vanished one) J lands on the first and K on the last. Stays at the ends. nil only when no row is shown.
    static func step(from key: String?, in rows: [Item], forward: Bool) -> String? {
        guard !rows.isEmpty else { return nil }
        guard let key, let at = rows.firstIndex(where: { Store.key($0) == key }) else {
            return Store.key(forward ? rows[0] : rows[rows.count - 1])
        }
        return Store.key(rows[min(max(at + (forward ? 1 : -1), 0), rows.count - 1)])
    }

    /// The row the highlight is on, among the rows shown; nil when it is gone (filtered away).
    static func item(_ key: String?, in visible: [Item]) -> Item? {
        guard let key else { return nil }
        return visible.first { Store.key($0) == key }
    }

    /// ⌥⌘↩ deploys the highlighted row (after the question): what the row's menu offers as "Deploy".
    static func canDeploy(_ i: Item, observer: Bool) -> Bool { i.deployable && !i.state.isActive && !observer }
    /// ⌥⌘R builds a failed row again.
    static func canRetry(_ i: Item, observer: Bool) -> Bool { canDeploy(i, observer: observer) && i.failed }
    /// ⌥⌘. stops a running deploy.
    static func canCancel(_ i: Item) -> Bool { i.state.isActive }

    /// Space ticks only what a click could tick: a deployable row with no deploy running.
    static func canTick(_ i: Item) -> Bool { i.deployable && !i.state.isActive }

    /// Return opens the details only where the row has them (a linked repo).
    static func canOpen(_ i: Item) -> Bool { i.repo != nil }

    /// ⌘L opens the build log where the row's menu offers it: the platform can show logs (`logs` false: it cannot).
    static func canShowLog(logs: Bool?) -> Bool { logs != false }

    /// ⌥⌘B opens the monthly budget of the highlighted row (IDEEN-28 10), as "Monthly budget …" in its menu: Vercel only.
    static func canEditBudget(_ i: Item) -> Bool { i.platform == .vercel }

    /// The budget as the sheet shows it: whole dollars without decimals, otherwise two; empty when none is set.
    static func budgetDraft(_ b: Double?) -> String {
        guard let b else { return "" }
        return b == b.rounded() ? String(format: "%.0f", b) : String(format: "%.2f", b)
    }

    /// ⌥⌘O opens the site of the highlighted row (IDEEN-23 9), as "Open site" in its menu: only a link SafeLink allows.
    static func siteURL(_ i: Item) -> URL? {
        guard let l = i.link, let u = URL(string: l), SafeLink.ok(u) else { return nil }
        return u
    }

    /// ⌥⌘G opens the repo of the highlighted row on its git host (IDEEN-24 9), as "Open the repo" in its menu:
    /// not in demo mode (the menu hides it there too), and only an address SafeLink allows.
    static func repoURL(_ i: Item, demo: Bool) -> URL? {
        guard !demo, let repo = i.repo, let u = URL(string: GitHost.web(repo)), SafeLink.ok(u) else { return nil }
        return u
    }

    /// ⇧⌥⌘K checks the site of the highlighted row now (IDEEN-24 10), as "Check the site now" in its menu: one request
    /// to a web address the row links to; nothing is deployed or rolled back. The result comes as a toast.
    static func canCheckSite(_ i: Item) -> Bool {
        guard let l = i.link, let u = URL(string: l) else { return false }
        return ["http", "https"].contains(u.scheme?.lowercased() ?? "")
    }

    /// ⌥⌘C copies the site address of the highlighted row (IDEEN-25 9), as "Copy the site address" under More:
    /// not in demo mode, where the menu hides it too.
    static func siteAddress(_ i: Item, demo: Bool) -> String? {
        guard !demo, let l = i.link, !l.isEmpty else { return nil }
        return l
    }
    static func addressToast(name: String) -> String { L("Address of \(name) copied", "Adresse von \(name) kopiert") }

    /// ⌥⌘E opens the highlighted row in its own window (IDEEN-25 10): the key of that window, where the menu offers
    /// "Open in its own window" (a row with a linked repo); nil otherwise.
    static func windowKey(_ i: Item) -> String? { canOpen(i) ? Store.key(i) : nil }

    /// ⌥⌘U shows the waiting commits of the highlighted row on its git host (IDEEN-26 9), as the menu does: only when
    /// commits wait and an address SafeLink allows is known.
    static func waitingCommitsURL(_ i: Item) -> URL? {
        guard let u = i.compareURL, SafeLink.ok(u) else { return nil }
        return u
    }

    /// ⌥⌘I copies the live commit (SHA) of the highlighted row (IDEEN-26 10), where the menu offers it: a known commit,
    /// not a row whose deploy was only triggered, not in demo mode.
    static func liveSha(_ i: Item, demo: Bool) -> String? {
        guard !demo, !i.triggered, let sha = i.lastSha, !sha.isEmpty else { return nil }
        return sha
    }
    static func shaToast(name: String, sha: String) -> String {
        L("Live commit of \(name) copied: \(String(sha.prefix(7)))", "Live-Commit von \(name) kopiert: \(String(sha.prefix(7)))")
    }

    /// ⌥⌘A copies the repo address of the highlighted row (IDEEN-27 9), as "Copy the repo address" under More: not in
    /// demo mode, where the menu hides it too.
    static func repoAddress(_ i: Item, demo: Bool) -> String? {
        guard !demo, let repo = i.repo else { return nil }
        return GitHost.web(repo)
    }

    /// ⌥⌘S copies the summary of the highlighted row (IDEEN-23 10), as "Copy summary" in its menu; the toast says so.
    static func summaryToast(name: String) -> String {
        L("Summary of \(name) copied", "Zusammenfassung von \(name) kopiert")
    }

    /// ⌥⌘N opens the note of the highlighted row (IDEEN-22 10): the text to start from, empty for a row without one.
    static func noteDraft(_ note: String?) -> String { note ?? "" }

    /// ⇧⌥⌘D opens the dashboard of the highlighted row at its host (IDEEN-29 10), as in its menu: Render by its
    /// address, Vercel through the script (which knows the team); nil when the address is not one SafeLink allows.
    enum Dashboard: Equatable { case address(URL), vercel }
    static func dashboard(_ i: Item) -> Dashboard? {
        if let u = i.dashboardURL { return SafeLink.ok(u) ? .address(u) : nil }
        return i.platform == .vercel ? .vercel : nil
    }

    /// ⌥⌘Y copies the name of the highlighted row (IDEEN-31 10), e.g. for `deploys` in a terminal; masked in demo mode.
    static func nameCopy(_ i: Item, demo: Bool) -> String { demo ? Demo.mask(i.name) : i.name }
    static func nameToast(_ name: String) -> String { L("Copied: \(name)", "Kopiert: \(name)") }

    /// The ticked rows as a Markdown table for a stand-up or a chat (IDEEN-NEU 193): name, host, state, what waits and when
    /// the last deploy was. Names are masked in demo mode; a `|` in a name is escaped; nothing is read from the network.
    static func markdownTable(_ rows: [Item], demo: Bool) -> String {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        var out = ["| " + [L("Project", "Projekt"), L("Host", "Anbieter"), L("State", "Zustand"), L("Waiting", "Wartend"),
                            L("Last live", "Zuletzt live")].joined(separator: " | ") + " |",
                   "| --- | --- | --- | --- | --- |"]
        for i in rows {
            let state: String
            switch Row.keyFigure(i) {
            case .failed: state = L("failed", "fehlgeschlagen")
            case .waiting: state = L("changes waiting", "Änderungen warten")
            case .unknown: state = L("state unknown", "Stand unbekannt")
            case .lastDeploy: state = L("up to date", "aktuell")
            case .never: state = L("never deployed", "nie deployt")
            }
            let waiting = i.hasNewCommits ? Row.waitingText(i) : "–"
            let last = i.lastAt.map { Row.ago($0) } ?? "–"
            out.append("| " + [demo ? Demo.mask(i.name) : i.name, i.platform.rawValue, state, waiting, last].map(cell).joined(separator: " | ") + " |")
        }
        return out.joined(separator: "\n")
    }

    /// ⌥⌘J copies the note of the highlighted row (IDEEN-31 9): nil without one, and in demo mode, where a note may
    /// name real things.
    static func noteCopy(_ note: String?, demo: Bool) -> String? {
        guard !demo, let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return nil }
        return n
    }

    /// ⌥⌘L copies the error of the highlighted row's failed deploy (IDEEN-30 10), as "Copy the error" in its menu
    /// (`Row.errorCopy`, secrets masked); nil when its last deploy did not fail here or left no message.
    static func errorText(_ i: Item) -> String? {
        guard case .failed(let m) = i.state, !m.isEmpty else { return nil }
        return Row.errorCopy(i, m)
    }

    /// ⌥⌘V copies the waiting commits of the highlighted row (IDEEN-30 9), as "Copy the waiting commits" in its
    /// menu (`Row.waitingCopy`): what the toast says.
    static func commitsToast(name: String) -> String {
        L("Waiting commits of \(name) copied", "Wartende Commits von \(name) kopiert")
    }

    /// ⌥⌘X turns "Critical" of the highlighted row on or off (IDEEN-29 9), as the toggle in its menu: what the toast says.
    static func criticalToast(name: String, critical: Bool) -> String {
        critical ? L("\(name) is critical: type its name to go live", "\(name) ist kritisch: zum Live-Schalten Namen tippen")
                 : L("\(name) is no longer critical", "\(name) ist nicht mehr kritisch")
    }

    /// ⇧⌥⌘P pins or unpins the highlighted row (IDEEN-22 9); the toast says which, as no menu shows it.
    static func pinToast(name: String, pinned: Bool) -> String {
        pinned ? L("\(name) is pinned to the top", "\(name) ist oben angeheftet")
               : L("\(name) is no longer pinned", "\(name) ist nicht mehr angeheftet")
    }

    /// The key (`Store.key`) of the next (or previous) row after `key` among `rows` that `match` picks, wrapping at the
    /// ends. Starts at the top (or bottom) when nothing is highlighted; nil when no shown row matches.
    static func jump(from key: String?, in rows: [Item], forward: Bool, to match: (Item) -> Bool) -> String? {
        let keys = rows.map { Store.key($0) }
        let hits = rows.indices.filter { match(rows[$0]) }
        guard let first = hits.first, let last = hits.last else { return nil }
        let at = key.flatMap { keys.firstIndex(of: $0) }
        if forward { return keys[hits.first { $0 > (at ?? -1) } ?? first] }
        return keys[hits.last { $0 < (at ?? keys.count) } ?? last]
    }

    /// ⇧⌥↓ / ⇧⌥↑: the next / previous row whose changes wait to go live (as the row shows it).
    static func waitingTarget(from key: String?, in rows: [Item], forward: Bool) -> String? {
        jump(from: key, in: rows, forward: forward) { Row.keyFigure($0) == .waiting }
    }
}

/// Esc in the main list (IDEEN-20 10): clears the search and "Changed only" when one of them is set; otherwise Esc
/// is left alone (a sheet or the system may want it).
enum EscapeClear {
    static func applies(search: String, onlyChanged: Bool) -> Bool {
        onlyChanged || !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
