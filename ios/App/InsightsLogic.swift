// Deploy Center for iPhone — Pure logic of the Insights page: grade, traffic light, calendar, review, hand-over note, tip of the day.
// No UIKit, so ios/Tests can check it. Reads only what the app already holds; starts nothing.

import Foundation

/// The health score (0...100) as a school grade, A to F.
enum HealthGrade {
    static func letter(_ score: Int) -> String {
        score >= 90 ? "A" : score >= 80 ? "B" : score >= 70 ? "C" : score >= 60 ? "D" : score >= 50 ? "E" : "F"
    }
}

/// "Can I deploy today?" at a glance: red when something failed, yellow when a build runs or it is a bad time
/// (Friday from 15:00, weekend), else green. It only advises; deploying stays a tap with Face ID.
enum DayLight {
    enum Light: Int { case green, yellow, red }
    enum Reason: Equatable { case failed(Int), building(Int), lateWeek, weekend }
    static func verdict(failed: Int, building: Int, now: Date = Date(), calendar: Calendar = .current) -> (light: Light, reasons: [Reason]) {
        var reasons: [Reason] = []
        if failed > 0 { reasons.append(.failed(failed)) }
        if building > 0 { reasons.append(.building(building)) }
        let wd = calendar.component(.weekday, from: now), hour = calendar.component(.hour, from: now)
        if wd == 1 || wd == 7 { reasons.append(.weekend) } else if wd == 6 && hour >= 15 { reasons.append(.lateWeek) }
        let light: Light = failed > 0 ? .red : reasons.isEmpty ? .green : .yellow
        return (light, reasons)
    }
}

/// One month of deploys, day by day, for a calendar grid.
enum DeployCalendar {
    struct Cell: Equatable { let day: Int; let good: Int; let failed: Int }
    struct Month: Equatable {
        /// Empty cells before the 1st, with the week starting on the calendar's first weekday.
        let leading: Int
        let cells: [Cell]
        var total: Int { cells.reduce(0) { $0 + $1.good + $1.failed } }
    }
    static func month(of date: Date, records: [DeployRecord], calendar: Calendar = .current) -> Month {
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date)),
              let days = calendar.range(of: .day, in: .month, for: start)?.count else { return Month(leading: 0, cells: []) }
        var good = [Int: Int](), failed = [Int: Int]()
        var seen = Set<String>()
        for r in records {
            guard let at = r.finishedAt ?? r.at, calendar.isDate(at, equalTo: start, toGranularity: .month), seen.insert(r.id).inserted else { continue }
            let d = calendar.component(.day, from: at)
            if r.failed { failed[d, default: 0] += 1 } else if r.reusable || r.current { good[d, default: 0] += 1 }
        }
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        return Month(leading: lead, cells: (1...days).map { Cell(day: $0, good: good[$0] ?? 0, failed: failed[$0] ?? 0) })
    }
}

/// A year in numbers, from the histories the app holds (the hosts keep only the latest deploys: it says "at least").
enum Review {
    struct Stats: Equatable {
        let deploys: Int, failures: Int
        let busiest: Date?          // the day with most deploys
        let cleanStreak: Int        // longest run of days with deploys and no failure
        var failureRate: Double { deploys + failures == 0 ? 0 : Double(failures) / Double(deploys + failures) }
    }
    static func stats(_ records: [DeployRecord], year: Int, calendar: Calendar = .current) -> Stats {
        var perDay = [Date: (good: Int, failed: Int)](), seen = Set<String>()
        for r in records {
            guard let at = r.finishedAt ?? r.at, calendar.component(.year, from: at) == year, seen.insert(r.id).inserted else { continue }
            let day = calendar.startOfDay(for: at)
            var v = perDay[day] ?? (0, 0)
            if r.failed { v.failed += 1 } else if r.reusable || r.current { v.good += 1 } else { continue }
            perDay[day] = v
        }
        let days = perDay.keys.sorted()
        var best = 0, run = 0, prev: Date?
        for d in days {
            let v = perDay[d]!
            if v.failed > 0 { run = 0 } else {
                if let p = prev, calendar.date(byAdding: .day, value: 1, to: p) == d || run == 0 { run += 1 } else { run = 1 }
                best = max(best, run)
            }
            prev = d
        }
        return Stats(deploys: perDay.values.reduce(0) { $0 + $1.good }, failures: perDay.values.reduce(0) { $0 + $1.failed },
                     busiest: perDay.max { ($0.value.good + $0.value.failed, $1.key) < ($1.value.good + $1.value.failed, $0.key) }?.key, cleanStreak: best)
    }
}

/// The text of a hand-over note: what is open right now. Names only when they are not masked.
enum HandoverNote {
    static func text(failed: [String], waiting: [String], building: [String], asOf: String) -> String {
        func line(_ title: String, _ names: [String]) -> String? {
            names.isEmpty ? nil : title + ": " + names.prefix(10).joined(separator: ", ") + (names.count > 10 ? " " + L("and \(names.count - 10) more", "und \(names.count - 10) weitere") : "")
        }
        let parts = [line(L("Failed", "Fehlgeschlagen"), failed), line(L("Waiting", "Wartend"), waiting), line(L("Building", "Läuft"), building)].compactMap { $0 }
        let body = parts.isEmpty ? L("Nothing is open.", "Nichts ist offen.") : parts.joined(separator: "\n")
        return L("Hand-over (as of \(asOf))", "Übergabe (Stand \(asOf))") + "\n" + body
    }
}

/// One tip a day, in turn.
enum TipOfDay {
    static func index(count: Int, now: Date = Date(), calendar: Calendar = .current) -> Int {
        count <= 0 ? 0 : ((calendar.ordinality(of: .day, in: .era, for: now) ?? 0) % count + count) % count
    }
}

/// Shown after an update: the last version the person has seen the news of.
enum WhatsNew {
    static let seenKey = "whatsNewSeen"
    static func unseen(current: String, _ d: UserDefaults = .standard) -> Bool { d.string(forKey: seenKey) != current }
    static func markSeen(_ current: String, _ d: UserDefaults = .standard) { d.set(current, forKey: seenKey) }
}
