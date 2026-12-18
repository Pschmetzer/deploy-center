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
    enum Reason: Equatable { case failed(Int), building(Int), lateWeek, weekend, night }
    static func verdict(failed: Int, building: Int, now: Date = Date(), calendar: Calendar = .current) -> (light: Light, reasons: [Reason]) {
        var reasons: [Reason] = []
        if failed > 0 { reasons.append(.failed(failed)) }
        if building > 0 { reasons.append(.building(building)) }
        let wd = calendar.component(.weekday, from: now), hour = calendar.component(.hour, from: now)
        if wd == 1 || wd == 7 { reasons.append(.weekend) } else if wd == 6 && hour >= 15 { reasons.append(.lateWeek) }
        if wd != 1 && wd != 7 && (hour >= 20 || hour < 6) { reasons.append(.night) }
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
        let busiestWeekday: Int?    // 1 = Sunday, as Calendar counts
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
        var weekdays = [Int: Int]()
        for (d, v) in perDay { weekdays[calendar.component(.weekday, from: d), default: 0] += v.good + v.failed }
        return Stats(deploys: perDay.values.reduce(0) { $0 + $1.good }, failures: perDay.values.reduce(0) { $0 + $1.failed },
                     busiest: perDay.max { ($0.value.good + $0.value.failed, $1.key) < ($1.value.good + $1.value.failed, $0.key) }?.key,
                     busiestWeekday: weekdays.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key, cleanStreak: best)
    }
}

/// The text of a hand-over note: what is open right now. Names only when they are not masked.
enum HandoverNote {
    static func text(failed: [String], waiting: [String], building: [String], asOf: String, cause: String? = nil) -> String {
        func line(_ title: String, _ names: [String]) -> String? {
            names.isEmpty ? nil : title + ": " + names.prefix(10).joined(separator: ", ") + (names.count > 10 ? " " + L("and \(names.count - 10) more", "und \(names.count - 10) weitere") : "")
        }
        let parts = [line(L("Failed", "Fehlgeschlagen"), failed), line(L("Waiting", "Wartend"), waiting), line(L("Building", "Läuft"), building)].compactMap { $0 }
        let body = parts.isEmpty ? L("Nothing is open.", "Nichts ist offen.")
            : parts.joined(separator: "\n") + (cause.map { "\n" + L("Likely cause: \($0)", "Wahrscheinliche Ursache: \($0)") } ?? "")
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

/// How long a failure lasts until the next good deploy, and how often each host fails.
enum Recovery {
    /// Median seconds from a failed deploy to the next good one, over all records given (one project's history each).
    static func typical(_ histories: [[DeployRecord]]) -> TimeInterval? {
        var times = [Double]()
        for h in histories {
            let ev = h.compactMap { r -> (Date, Bool)? in
                guard let at = r.finishedAt ?? r.at else { return nil }
                if r.failed { return (at, false) }
                return r.reusable || r.current ? (at, true) : nil
            }.sorted { $0.0 < $1.0 }
            var failedAt: Date?
            for (at, good) in ev {
                if !good { if failedAt == nil { failedAt = at } }
                else if let f = failedAt { times.append(at.timeIntervalSince(f)); failedAt = nil }
            }
        }
        return HealthFormula.median(times)
    }
    /// "45 min", "3 h", "2 days".
    static func words(_ s: TimeInterval) -> String {
        s < 5400 ? L("\(max(1, Int((s / 60).rounded()))) min", "\(max(1, Int((s / 60).rounded()))) Min.")
            : s < 172800 ? L("\(Int((s / 3600).rounded())) h", "\(Int((s / 3600).rounded())) Std.")
            : L("\(Int((s / 86400).rounded())) days", "\(Int((s / 86400).rounded())) Tage")
    }
    /// Failure share per host, 0...1; hosts without any deploy are left out.
    static func rates(_ byHost: [String: [DeployRecord]]) -> [(host: String, rate: Double)] {
        byHost.compactMap { host, rs in
            let f = rs.filter(\.failed).count, g = rs.filter { $0.reusable || $0.current }.count
            return f + g == 0 ? nil : (host, Double(f) / Double(f + g))
        }.sorted { ($0.rate, $1.host) > ($1.rate, $0.host) }
    }
}
