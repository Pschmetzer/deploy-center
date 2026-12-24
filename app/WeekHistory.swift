// Deploy Center — The weekly goal over time: one note in the week the limit is reached, and the
// deploys of the last weeks as a small line under the goal.

import Charts
import SwiftUI

extension WeekGoals {
    /// Deploys per week for the last `count` weeks, the running one last; the same weeks as the goals. Pure.
    nonisolated static func history(_ list: [JournalEntry], count: Int = 8, now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        guard let monday = mondayStart(now, calendar: calendar) else { return [] }
        let outcomes = JournalStats.outcomes(list)
        return (0..<count).reversed().map { back in
            let start = calendar.date(byAdding: .weekOfYear, value: -back, to: monday) ?? monday
            let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) ?? now
            return outcomes.filter { $0.at >= start && $0.at < end && $0.at <= now }.count
        }
    }
}

struct WeekSparkline: View {
    let weeks: [Int]
    var body: some View {
        Chart(Array(weeks.enumerated()), id: \.offset) { week in
            LineMark(x: .value(L("Week", "Woche"), week.offset), y: .value(L("Deploys", "Deploys"), week.element))
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .frame(height: 28)
        .accessibilityLabel(L("Deploys per week, oldest first: ", "Deploys pro Woche, älteste zuerst: ") + weeks.map(String.init).joined(separator: ", "))
    }
}

extension Store {
    /// Once a week, when this week's deploys reach the "at most" goal of Settings.
    func goalNoticeIfDue(now: Date) {
        let d = UserDefaults.standard, goal = d.integer(forKey: "weeklyGoal")
        guard goal > 0, let monday = WeekGoals.mondayStart(now) else { return }
        let week = String(Int(monday.timeIntervalSince1970))
        guard d.string(forKey: "goalTold") != week else { return }
        Task {
            let n = await Task.detached { WeekGoals.thisWeek(Journal.load(limit: 500), now: now) }.value
            guard n >= goal, d.string(forKey: "goalTold") != week else { return }
            Notify.remind(L("Weekly limit reached", "Wochenlimit erreicht"),
                          L("\(n) of \(goal) deploys this week.", "\(n) von \(goal) Deploys diese Woche."), id: "week-goal") { sent in
                if sent { UserDefaults.standard.set(week, forKey: "goalTold") }
            }
        }
    }
}
