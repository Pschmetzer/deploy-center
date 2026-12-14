// Deploy Center — Pure helpers of the Store (no state): summary of a run, costs, times. Kept apart from Store.swift.

import Foundation

extension Store {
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
    nonisolated static func summary(_ states: [(RunState, cancelled: Bool)], unknown: Int = 0) -> (title: String, ok: Bool) {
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
        if skipped > 0 { title += L(", \(skipped) skipped", ", \(skipped) übersprungen") }
        if stopped > 0 { title += L(", \(stopped) cancelled", ", \(stopped) abgebrochen") }
        // A run whose end nobody knows is no success.
        if unknown > 0 { title += L(", \(unknown) unknown", ", \(unknown) unbekannt") }
        return (title, bad == 0 && unknown == 0)
    }

    /// One project's builds at the week's pace, a month long. Nil when its costs are not known.
    nonisolated static func projectMonth(build: Double, days: Int) -> Double? { days > 0 ? build / Double(days) * 30 : nil }
}
