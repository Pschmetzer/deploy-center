// Deploy Center — Pure helpers of the Store (no state): summary of a run, costs, times. Kept apart from Store.swift.

import Foundation

extension Store {
    nonisolated static func refreshDue(since last: Date, minutes: Int, now: Date = Date()) -> Bool {
        now.timeIntervalSince(last) >= Double(minutes) * 60
    }

    /// Whether a merged fix may tick this row by itself: only once the risk of what waits is known and not red
    /// (a migration, deleted data), and never a commit a rollback took off production.
    nonisolated static func fixMayTick(_ i: Item, rolledBack: Data?) -> Bool {
        guard let risk = i.risk, !risk.isRed else { return false }
        return !RolledBack.holds(rolledBack, platform: i.platform.cli, name: i.name, head: i.headSha)
    }

    /// The last 100 keys, and always those of rows still showing a merged fix, so one is not ticked again.
    nonisolated static func keepPreselected(_ seen: [String], current: Set<String>) -> [String] {
        let recent = Set(seen.suffix(100))
        return seen.filter { recent.contains($0) || current.contains($0) }
    }
    nonisolated static func retryDelay(attempt: Int) -> Int { attempt >= 5 ? 0 : min(25 << attempt, 400) }

    /// Minutes until a queued build starts: it waits for ceil(place / parallel) - 1 rounds of builds.
    /// Nil when it starts at once or the usual time is unknown.
    nonisolated static func queueETA(place: Int, parallel: Int, usualMinutes: Double?) -> Int? {
        guard let u = usualMinutes, u > 0, place > 1, parallel >= 1 else { return nil }
        let rounds = (place + parallel - 1) / parallel - 1
        return rounds > 0 ? max(1, Int((Double(rounds) * u).rounded())) : nil
    }

    /// The line under the deploy confirmation: what the chosen builds cost, about (an average build
    /// of the week each, where known), and a warning once the month's pace is past the budget.
    nonisolated static func costNote(perBuild: [Double?], month: Double?, budget: Double) -> String {
        var parts: [String] = []
        let known = perBuild.compactMap { $0 }
        if !known.isEmpty {
            let sum = uiMoney(known.reduce(0, +))
            parts.append(known.count == perBuild.count
                         ? L("These builds cost about \(sum).", "Diese Builds kosten etwa \(sum).")
                         : L("About \(sum) for \(known.count) of \(perBuild.count) builds (the others unknown).",
                             "Etwa \(sum) für \(known.count) von \(perBuild.count) Builds (die anderen unbekannt)."))
        }
        if budget > 0, let m = month, m > budget {
            parts.append(L("The monthly budget of \(uiMoney(budget)) is used up at this pace (≈ \(uiMoney(m))).",
                           "Das Monatsbudget von \(uiMoney(budget)) ist bei diesem Tempo aufgebraucht (≈ \(uiMoney(m)))."))
        }
        return parts.isEmpty ? "" : "\n\n" + parts.joined(separator: " ")
    }

    /// The short form for the bottom bar: "≈ $0.42" for the known builds, "≈ $0.42+" when some are unknown, "" when none is.
    nonisolated static func selectionCost(perBuild: [Double?]) -> String {
        let known = perBuild.compactMap { $0 }
        guard !known.isEmpty else { return "" }
        let sum = uiMoney(known.reduce(0, +))
        return "≈ " + sum + (known.count < perBuild.count ? "+" : "")
    }

    /// Build costs for the month (see `CostForecast.monthEstimate`): so far plus the pace of the last
    /// 7 whole days for the days to come (billing days are UTC, like `today`).
    nonisolated static func monthPace(_ days: [Costs.Day], today: String) -> Double? {
        CostForecast.monthEstimate(days, today: today)
    }

    /// A login or key that was fine at the start and has run out since: the script says
    /// "HTTP 401/403", "wrong or expired" or "not logged in".
    nonisolated static func isAuthFailure(_ text: String) -> Bool {
        let t = text.lowercased()
        // GitHub answers 403 for a spent rate limit too: that login is fine.
        if t.contains("http 403"), !t.contains("rate limit") { return true }
        return ["http 401", "wrong or expired", "not logged in", "vercel login", "bad credentials"].contains { t.contains($0) }
    }

    /// Seconds until a reload after the reset (30 s later), or nil: budget not low, or the reset is
    /// past or more than an hour away (a wrong clock).
    nonisolated static func budgetReloadDelay(_ b: Budget, now: Date = Date()) -> Double? {
        guard b.remaining < 300 else { return nil }
        let wait = b.reset - now.timeIntervalSince1970 + 30
        return wait > 0 && wait <= 3630 ? wait : nil
    }

    /// "5 live, 1 failed, 3 skipped": every way a row of the run ended, so none is left out of the sum.
    nonisolated static func summary(_ states: [(RunState, cancelled: Bool)], unknown: Int = 0, previews: Int = 0) -> (title: String, ok: Bool) {
        var ok = 0, bad = 0, stopped = 0, skipped = 0
        for (s, byPerson) in states {
            switch s {
            case .done: ok += 1
            case .failed: if byPerson { stopped += 1 } else { bad += 1 }
            case .skipped: skipped += 1
            case .idle: if byPerson { stopped += 1 }   // stopped in the queue, before it started
            default: break
            }
        }
        var title = L("\(ok) live, \(bad) failed", "\(ok) live, \(bad) fehlgeschlagen")
        // A preview that was built changed nothing in production, so it is not among the "live".
        if previews > 0 { title += L(", \(plural(previews, "preview", "previews")) ready", ", \(plural(previews, "Vorschau", "Vorschauen")) fertig") }
        if skipped > 0 { title += L(", \(skipped) skipped", ", \(skipped) übersprungen") }
        if stopped > 0 { title += L(", \(stopped) cancelled", ", \(stopped) abgebrochen") }
        // A run whose end nobody knows is no success.
        if unknown > 0 { title += L(", \(unknown) unknown", ", \(unknown) unbekannt") }
        return (title, bad == 0 && unknown == 0)
    }

    /// One project's builds at the week's pace, a month long. Nil when its costs are not known.
    nonisolated static func projectMonth(build: Double, days: Int) -> Double? { days > 0 ? build / Double(days) * 30 : nil }

    /// Rows whose auto-deploy was off at the last read and is on now (FEA-060): someone turned it on
    /// in the dashboard, or a new connection did. The first read of a run says nothing.
    nonisolated static func autoOnAgain(old: [Item], fresh: [Item]) -> [Item] {
        let was = Dictionary(old.map { ($0.id, $0.auto) }, uniquingKeysWith: { a, _ in a })
        return fresh.filter { $0.auto && was[$0.id] == false }
    }

    /// Whether a reload keeps the row's state: always while it runs; an end state (live, failed,
    /// skipped) only while the branch has no commit that came after it.
    nonisolated static func keepsState(old o: Item, fresh n: Item) -> Bool {
        if o.state == .idle { return false }
        if o.state.isActive { return true }
        // Built again successfully somewhere else (the dashboard): the failure here is history.
        if case .failed = o.state, let since = o.startedAt, let at = n.lastAt, at > since, !n.anyFailure { return false }
        guard let was = o.headSha, !was.isEmpty, let now = n.headSha else { return false }
        return was == now
    }

    /// "Last build 8 min, usually 3 min": what the percentage in the row compares.
    static func slowdownTimes(_ d: [Double]) -> (last: Int, usual: Int)? {
        guard slowdown(d) != nil, let last = d.last, let usual = median(Array(d.dropLast())) else { return nil }
        return (max(1, Int((last / 60).rounded())), max(1, Int((usual / 60).rounded())))
    }

    /// The body of "X is live": the host, and when this build took clearly longer than usual, "Build 8 min (usually 3 min)".
    static func liveBody(_ host: String, slowdown t: (last: Int, usual: Int)?) -> String {
        guard let t else { return host }
        return host + " · " + L("Build \(t.last) min (usually \(t.usual) min)", "Build \(t.last) Min (sonst \(t.usual) Min)")
    }

    static func slowdown(_ d: [Double]) -> Int? {
        guard d.count >= 3, let last = d.last, let usual = median(Array(d.dropLast())), usual > 0,
              last > usual * 1.4, last - usual >= 60 else { return nil }
        return Int(((last / usual - 1) * 100).rounded())
    }
}
