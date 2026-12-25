// Deploy Center — a weekly goal ("at most N deploys") and projects without a deploy for a long
// time, both from this Mac's journal. Pure rules first (tested), the settings section after.

import SwiftUI

enum WeekGoals {
    /// The one week start the goals, the streak and the Monday review share: Monday 00:00 of the week
    /// `now` is in, whatever the region's first weekday (the settings say "Mon–today").
    nonisolated static func mondayStart(_ now: Date, calendar: Calendar = .current) -> Date? {
        var cal = calendar; cal.firstWeekday = 2
        return cal.dateInterval(of: .weekOfYear, for: now)?.start
    }

    /// Deploys that went somewhere since Monday 00:00 of the week `now` is in.
    nonisolated static func thisWeek(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let start = mondayStart(now, calendar: calendar) else { return 0 }
        return JournalStats.outcomes(list).filter { $0.at >= start && $0.at <= now }.count
    }

    /// Failed deploys since Monday 00:00 (same week as `thisWeek`).
    nonisolated static func failedThisWeek(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let start = mondayStart(now, calendar: calendar) else { return 0 }
        return JournalStats.outcomes(list).filter { $0.kind == .failed && $0.at >= start && $0.at <= now }.count
    }

    /// Whole weeks (Monday to Sunday) before this one, back from the last, in a row with at most
    /// `maxFailed` failed deploys. A week without any deploy counts as clean only once the journal
    /// reaches back to it; the walk stops at the journal's first entry's week. At most 52.
    nonisolated static func cleanStreak(_ list: [JournalEntry], maxFailed: Int, now: Date = Date(), calendar: Calendar = .current) -> Int {
        var cal = calendar; cal.firstWeekday = 2
        let outcomes = JournalStats.outcomes(list)
        guard maxFailed >= 0, let first = outcomes.map(\.at).min(),
              var end = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        // Failures by the week they fall in, counted once.
        var failed: [Date: Int] = [:]
        for e in outcomes where e.kind == .failed {
            if let w = cal.dateInterval(of: .weekOfYear, for: e.at)?.start { failed[w, default: 0] += 1 }
        }
        let oldest = cal.dateInterval(of: .weekOfYear, for: first)?.start ?? first
        var n = 0
        while n < 52, let start = cal.date(byAdding: .weekOfYear, value: -1, to: end), start >= oldest {
            if failed[start, default: 0] > maxFailed { break }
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

    /// Of the projects that wait, how many started waiting less than 7 days ago.
    @MainActor static func fresh(_ items: [Item], now: Date = Date()) -> (fresh: Int, total: Int) {
        let waiting = items.filter(\.hasNewCommits)
        return (waiting.filter { ($0.oldestPendingAt.map { now.timeIntervalSince($0) } ?? 0) <= 7 * 86400 }.count, waiting.count)
    }

    /// Projects whose last deploy is older than `days`, oldest first, as "platform/name".
    nonisolated static func idle(_ list: [JournalEntry], days: Int = 90, now: Date = Date()) -> [(project: String, last: Date)] {
        var last: [String: Date] = [:]
        for e in JournalStats.outcomes(list) { let k = "\(e.platform)/\(e.name)"; if (last[k] ?? .distantPast) < e.at { last[k] = e.at } }
        let limit = now.addingTimeInterval(-Double(days) * 86400)
        return last.filter { $0.value < limit }.map { (project: $0.key, last: $0.value) }.sorted { $0.last < $1.last }
    }

    /// Idle projects that still exist and are not hidden, as the journal remembers deleted and renamed ones for good.
    /// Only a platform whose list has loaded (`loaded`, lowercase names) is judged; the others stay as they are, since
    /// their absence is not known yet. The platform part is compared lowercase (journals hold both spellings). Pure.
    nonisolated static func existing(_ idle: [(project: String, last: Date)], keys: Set<String>, loaded: Set<String>) -> [(project: String, last: Date)] {
        idle.filter { i in
            let k = canonical(i.project)
            guard let platform = k.split(separator: "/", maxSplits: 1).first, loaded.contains(String(platform)) else { return true }
            return keys.contains(k)
        }
    }

    /// "Platform/name" with the platform lowercased; the project name keeps its case.
    nonisolated static func canonical(_ key: String) -> String {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        return parts.count == 2 ? parts[0].lowercased() + "/" + parts[1] : key
    }
}

/// What the goals section shows, worked out from the history in one go.
struct GoalFigures {
    var thisWeek = 0, failedThisWeek = 0, streak = 0
    var line: String?, before: String?
    var idle: [(project: String, last: Date)] = []
    var weeks: [Int] = []
}

struct GoalsSection: View {
    @ObservedObject var store: Store
    /// The goal the other way round: nothing older than 7 days waits. Display only.
    @AppStorage("freshGoal") private var freshGoal = false
    @State private var allIdle = false
    /// A project without a deploy for this many days counts as idle.
    @AppStorage("idleDays") private var idleDays = 90
    @AppStorage("weeklyGoal") private var goal = 0
    /// 0 = off. "At least this many deploys a week".
    @AppStorage("weeklyMinGoal") private var minGoal = 0
    /// 0 = off. "At most this many failed deploys a week".
    @AppStorage("weeklyFailGoal") private var failGoal = 0
    @State private var figures = GoalFigures()
    @State private var appended = 0
    var body: some View {
        Section(L("Goals and idle projects", "Ziele und ruhende Projekte")) {
            HStack {
                Text(L("At most this many deploys a week (0 = off)", "Höchstens so viele Deploys pro Woche (0 = aus)"))
                Spacer()
                GoalField(value: $goal, label: L("Weekly deploy goal", "Wochenziel für Deploys"))
            }
            let n = figures.thisWeek
            if goal > 0 {
                let s = WeekGoals.state(count: n, goal: goal)
                Text(L("This week (Mon–today): \(n) of \(goal)", "Diese Woche (Mo–heute): \(n) von \(goal)")
                     + (s == .over ? L(" · over the goal", " · über dem Ziel") : (s == .last ? L(" · goal reached", " · Ziel erreicht") : "")))
                    .foregroundStyle(s == .over ? Color.warningText : (s == .last ? Color.warningText : Color.secondary))
                if figures.weeks.contains(where: { $0 > 0 }) { WeekSparkline(weeks: figures.weeks) }
            }
            HStack {
                Text(L("At least this many deploys a week (0 = off)", "Mindestens so viele Deploys pro Woche (0 = aus)"))
                Spacer()
                GoalField(value: $minGoal, label: L("Weekly minimum of deploys", "Wochen-Minimum für Deploys"))
            }
            if minGoal > 0 {
                let left = minGoal - figures.thisWeek
                Text(L("This week (Mon–today): \(figures.thisWeek) of at least \(minGoal)", "Diese Woche (Mo–heute): \(figures.thisWeek) von mindestens \(minGoal)")
                     + (left > 0 ? L(" · \(left) to go", " · noch \(left)") : L(" · goal reached", " · Ziel erreicht")))
                    .foregroundStyle(left > 0 ? Color.secondary : Color.successText)
            }
            HStack {
                Text(L("At most this many failed deploys a week (0 = off)", "Höchstens so viele Fehler pro Woche (0 = aus)"))
                Spacer()
                GoalField(value: $failGoal, label: L("Weekly failure goal", "Wochenziel für Fehler"))
            }
            if failGoal > 0 {
                let f = figures.failedThisWeek
                let s = WeekGoals.state(count: f, goal: failGoal)
                let streak = figures.streak
                Text(L("Failed this week (Mon–today): \(f) of \(failGoal)", "Fehler diese Woche (Mo–heute): \(f) von \(failGoal)")
                     + (streak > 0 ? " · " + L(plural(streak, "week", "weeks") + " in a row within the goal", plural(streak, "Woche", "Wochen") + " in Folge im Ziel") : ""))
                    .foregroundStyle(s == .over ? Color.warningText : Color.secondary)
            }
            Toggle(L("Goal: nothing waits longer than 7 days", "Ziel: nichts wartet länger als 7 Tage"), isOn: $freshGoal)
            if freshGoal {
                let p = WeekGoals.fresh(store.allItems.filter { !store.isHidden($0) })
                if p.total == p.fresh {
                    Text(L("Reached: nothing is older than 7 days.", "Erreicht: nichts ist älter als 7 Tage.")).foregroundStyle(.secondary)
                } else {
                    ProgressView(value: Double(p.fresh), total: Double(max(1, p.total))) {
                        Text(L("\(p.fresh) of \(p.total) waiting projects are younger than 7 days", "\(p.fresh) von \(p.total) wartenden Projekten sind jünger als 7 Tage"))
                    }
                }
            }
            // The week in review: the last 7 days, and the 7 before them for comparison.
            if let line = figures.line {
                Text(L("Last 7 days: ", "Letzte 7 Tage: ") + line)
                if let before = figures.before {
                    Text(L("The 7 days before: ", "Die 7 Tage davor: ") + before).font(.caption).foregroundStyle(.secondary)
                }
            }
            Stepper(L("Idle after \(idleDays) days without a deploy", "Ruhend nach \(idleDays) Tagen ohne Deploy"), value: $idleDays, in: 30...365, step: 30)
            let live = Set(store.allItems.filter { !store.isHidden($0) }.map { WeekGoals.canonical("\($0.platform.rawValue)/\($0.name)") })
            let idle = WeekGoals.existing(figures.idle, keys: live,
                                          loaded: Set(Platform.allCases.filter { store.loadedAt[$0] != nil }.map { $0.rawValue.lowercased() }))
            if !idle.isEmpty {
                Text(L("No deploy for \(idleDays) days (consider pausing):", "Seit \(idleDays) Tagen kein Deploy (Pausieren erwägen):")).font(.caption)
                ForEach(idle.prefix(allIdle ? idle.count : 8), id: \.project) { i in
                    // "platform/name": only the name is a project's, so only it is masked in demo mode.
                    let parts = i.project.split(separator: "/", maxSplits: 1).map(String.init)
                    Button((parts.count == 2 ? parts[0] + "/" + Demo.mask(parts[1]) : Demo.mask(i.project)) + " · " + uiDate(i.last)) {
                        store.pendingShow = .init(name: parts.last ?? i.project, key: nil); NotifyRouter.shared.onOpen?(nil)
                    }
                    .buttonStyle(.link).font(.caption).help(L("Show the project in the list", "Projekt in der Liste zeigen"))
                }
                if idle.count > 8 {
                    Button(allIdle ? L("Show fewer", "Weniger anzeigen") : L("Show all \(idle.count)", "Alle \(idle.count) zeigen")) { allIdle.toggle() }
                        .buttonStyle(.link).font(.caption)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in appended += 1 }
        .task(id: "\(failGoal)/\(idleDays)/\(appended)") {
            let max = failGoal, days = idleDays
            let f = await Task.detached(priority: .userInitiated) {
                let entries = Journal.load(limit: .max), p = JournalStats.periods(entries, days: 7)
                return GoalFigures(thisWeek: WeekGoals.thisWeek(entries), failedThisWeek: WeekGoals.failedThisWeek(entries),
                                   streak: WeekGoals.cleanStreak(entries, maxFailed: max),
                                   line: JournalStats.summaryLine(p.recent), before: JournalStats.summaryLine(p.before),
                                   idle: WeekGoals.idle(entries, days: days), weeks: WeekGoals.history(entries))
            }.value
            // Goal stepped again meanwhile: the newer task brings the figures for the goal on screen.
            guard !Task.isCancelled else { return }
            figures = f
        }
    }
}

/// A goal from 0 to 999: typed, or stepped.
struct GoalField: View {
    @Binding var value: Int
    let label: String
    var body: some View {
        HStack(spacing: 4) {
            TextField("0", value: Binding(get: { value }, set: { value = min(999, max(0, $0)) }), format: .number)
                .labelsHidden().frame(width: 56).multilineTextAlignment(.trailing).monospacedDigit()
                .accessibilityLabel(label)
            Stepper(label, value: $value, in: 0...999).labelsHidden()
        }
    }
}
