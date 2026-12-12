// Deploy Center — a weekly goal ("at most N deploys") and projects without a deploy for a long
// time, both from this Mac's journal. Pure rules first (tested), the settings section after.

import SwiftUI

enum WeekGoals {
    /// Deploys that went somewhere since Monday 00:00 of the week `now` is in.
    nonisolated static func thisWeek(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> Int {
        var cal = calendar; cal.firstWeekday = 2
        guard let start = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        return JournalStats.outcomes(list).filter { $0.at >= start && $0.at <= now }.count
    }

    /// Failed deploys since Monday 00:00 (same week as `thisWeek`).
    nonisolated static func failedThisWeek(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> Int {
        var cal = calendar; cal.firstWeekday = 2
        guard let start = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        return JournalStats.outcomes(list).filter { $0.kind == .failed && $0.at >= start && $0.at <= now }.count
    }

    /// Whole weeks (Monday to Sunday) before this one, back from the last, in a row with at most
    /// `maxFailed` failed deploys. A week without any deploy counts as clean only once the journal
    /// reaches back to it; the walk stops at the journal's first entry's week. At most 52.
    nonisolated static func cleanStreak(_ list: [JournalEntry], maxFailed: Int, now: Date = Date(), calendar: Calendar = .current) -> Int {
        var cal = calendar; cal.firstWeekday = 2
        guard maxFailed >= 0, let first = JournalStats.outcomes(list).map(\.at).min(),
              var end = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        var n = 0
        while n < 52, let start = cal.date(byAdding: .weekOfYear, value: -1, to: end), start >= (cal.dateInterval(of: .weekOfYear, for: first)?.start ?? first) {
            let failed = JournalStats.outcomes(list).filter { $0.kind == .failed && $0.at >= start && $0.at < end }.count
            if failed > maxFailed { break }
            n += 1; end = start
        }
        return n
    }

    enum State: Equatable { case off, ok, last, over }
    /// "At most N": green below N, "last" when N is reached (one more is over), over above N. 0 = no goal.
    nonisolated static func state(count: Int, goal: Int) -> State {
        guard goal > 0 else { return .off }
        return count > goal ? .over : (count >= goal ? .last : .ok)
    }

    /// Projects whose last deploy is older than `days`, oldest first, as "platform/name".
    nonisolated static func idle(_ list: [JournalEntry], days: Int = 90, now: Date = Date()) -> [(project: String, last: Date)] {
        var last: [String: Date] = [:]
        for e in JournalStats.outcomes(list) { let k = "\(e.platform)/\(e.name)"; if (last[k] ?? .distantPast) < e.at { last[k] = e.at } }
        let limit = now.addingTimeInterval(-Double(days) * 86400)
        return last.filter { $0.value < limit }.map { (project: $0.key, last: $0.value) }.sorted { $0.last < $1.last }
    }
}

struct GoalsSection: View {
    @AppStorage("weeklyGoal") private var goal = 0
    /// 0 = off. "At most this many failed deploys a week".
    @AppStorage("weeklyFailGoal") private var failGoal = 0
    @State private var entries: [JournalEntry] = []
    var body: some View {
        Section(L("Goals and idle projects", "Ziele und ruhende Projekte")) {
            HStack {
                Text(L("At most this many deploys a week (0 = off)", "Höchstens so viele Deploys pro Woche (0 = aus)"))
                Spacer()
                Stepper(value: $goal, in: 0...999) { Text("\(goal)").monospacedDigit() }
                    .accessibilityLabel(L("Weekly deploy goal", "Wochenziel für Deploys"))
            }
            let n = WeekGoals.thisWeek(entries)
            if goal > 0 {
                let s = WeekGoals.state(count: n, goal: goal)
                Text(L("This week (Mon–today): \(n) of \(goal)", "Diese Woche (Mo–heute): \(n) von \(goal)")
                     + (s == .over ? L(" · over the goal", " · über dem Ziel") : (s == .last ? L(" · goal reached", " · Ziel erreicht") : "")))
                    .foregroundStyle(s == .over ? Color.warningText : (s == .last ? Color.warningText : Color.secondary))
            }
            HStack {
                Text(L("At most this many failed deploys a week (0 = off)", "Höchstens so viele Fehler pro Woche (0 = aus)"))
                Spacer()
                Stepper(value: $failGoal, in: 0...999) { Text("\(failGoal)").monospacedDigit() }
                    .accessibilityLabel(L("Weekly failure goal", "Wochenziel für Fehler"))
            }
            if failGoal > 0 {
                let f = WeekGoals.failedThisWeek(entries)
                let s = WeekGoals.state(count: f, goal: failGoal)
                let streak = WeekGoals.cleanStreak(entries, maxFailed: failGoal)
                Text(L("Failed this week (Mon–today): \(f) of \(failGoal)", "Fehler diese Woche (Mo–heute): \(f) von \(failGoal)")
                     + (streak > 0 ? L(" · \(streak) weeks in a row within the goal", " · \(streak) Wochen in Folge im Ziel") : ""))
                    .foregroundStyle(s == .over ? Color.warningText : Color.secondary)
            }
            // The week in review: the last 7 days, and the 7 before them for comparison.
            let p = JournalStats.periods(entries, days: 7)
            if let line = JournalStats.summaryLine(p.recent) {
                Text(L("Last 7 days: ", "Letzte 7 Tage: ") + line)
                if let before = JournalStats.summaryLine(p.before) {
                    Text(L("The 7 days before: ", "Die 7 Tage davor: ") + before).font(.caption).foregroundStyle(.secondary)
                }
            }
            let idle = WeekGoals.idle(entries)
            if !idle.isEmpty {
                Text(L("No deploy for 90 days (consider pausing):", "Seit 90 Tagen kein Deploy (Pausieren erwägen):")).font(.caption)
                ForEach(idle.prefix(8), id: \.project) { i in
                    // "platform/name": only the name is a project's, so only it is masked in demo mode.
                    let parts = i.project.split(separator: "/", maxSplits: 1).map(String.init)
                    Text((parts.count == 2 ? parts[0] + "/" + Demo.mask(parts[1]) : Demo.mask(i.project)) + " · " + uiDate(i.last)).font(.caption).foregroundStyle(.secondary)
                }
                if idle.count > 8 {
                    Text(L("+\(idle.count - 8) more", "+\(idle.count - 8) weitere")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task { entries = Journal.load(limit: .max) }
    }
}
