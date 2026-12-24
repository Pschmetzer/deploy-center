// Deploy Center for iPhone — Pure logic of the Insights page: grade, traffic light, calendar, review, hand-over note, tip of the day.
// No UIKit, so ios/Tests can check it. Reads only what the app already holds; starts nothing.

import Foundation

/// The health score (0...100) as a school grade, A to F.
enum HealthGrade {
    static func letter(_ score: Int) -> String {
        score >= 90 ? "A" : score >= 80 ? "B" : score >= 70 ? "C" : score >= 60 ? "D" : score >= 50 ? "E" : "F"
    }
    /// The scale in words, shown with the grade: the English school scale has no E, so it is said what each letter means.
    static var scale: String {
        L("A from 90, B from 80, C from 70, D from 60, E from 50, F below 50 (of 100).",
          "A ab 90, B ab 80, C ab 70, D ab 60, E ab 50, F unter 50 (von 100).")
    }
}

/// "Can I deploy today?" at a glance: red when deploys are frozen or something failed, unknown while no project is
/// loaded, yellow when a build runs or it is a bad time
/// (Friday from 16:00 as in `DeployWarnings.fridayFromHour`, weekend), else green. It only advises; deploying stays a tap with Face ID.
enum DayLight {
    enum Light: Int { case green, yellow, red, unknown }
    enum Reason: Equatable { case frozen, notLoaded, failed(Int), building(Int), bigQueue(Int), lateWeek, weekend, night }
    static func verdict(failed: Int, building: Int, bigQueue: Int = 0, frozen: Bool = false, loaded: Bool = true, now: Date = Date(),
                        calendar: Calendar = .current) -> (light: Light, reasons: [Reason]) {
        var reasons: [Reason] = []
        if frozen { reasons.append(.frozen) }
        if !loaded { reasons.append(.notLoaded) }
        if failed > 0 { reasons.append(.failed(failed)) }
        if building > 0 { reasons.append(.building(building)) }
        // Many commits wait and one of them migrates (DeployWarnings.migrationInBigQueue).
        if bigQueue > 0 { reasons.append(.bigQueue(bigQueue)) }
        let wd = calendar.component(.weekday, from: now), hour = calendar.component(.hour, from: now)
        if wd == 1 || wd == 7 { reasons.append(.weekend) } else if wd == 6 && hour >= DeployWarnings.fridayFromHour { reasons.append(.lateWeek) }
        if wd != 1 && wd != 7 && (hour >= 20 || hour < 6) { reasons.append(.night) }
        let light: Light = frozen || failed > 0 ? .red : !loaded ? .unknown : reasons.isEmpty ? .green : .yellow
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
        var failed: Int { cells.reduce(0) { $0 + $1.failed } }
        /// "12 deploys, 2 failed" (or just "12 deploys" when none failed): the month at a glance.
        var countText: String {
            let n = plural(total, ("deploy", "Deploy"), ("deploys", "Deploys"))
            return failed == 0 ? n : L("\(n), \(failed) failed", "\(n), \(failed) fehlgeschlagen")
        }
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
        var busiestCount = 0        // deploys on the busiest day
        var failureRate: Double { deploys + failures == 0 ? 0 : Double(failures) / Double(deploys + failures) }
    }
    /// Only the records of `year` (finished, else started, in it): so recovery time and host rates under "This year" match the heading.
    static func inYear(_ records: [DeployRecord], year: Int, calendar: Calendar = .current) -> [DeployRecord] {
        records.filter { r in (r.finishedAt ?? r.at).map { calendar.component(.year, from: $0) == year } ?? false }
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
        let busiest = perDay.max { ($0.value.good + $0.value.failed, $1.key) < ($1.value.good + $1.value.failed, $0.key) }
        return Stats(deploys: perDay.values.reduce(0) { $0 + $1.good }, failures: perDay.values.reduce(0) { $0 + $1.failed },
                     busiest: busiest?.key,
                     busiestWeekday: weekdays.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key, cleanStreak: best,
                     busiestCount: busiest.map { $0.value.good + $0.value.failed } ?? 0)
    }
}

/// The text of a hand-over note: what is open right now. Names only when they are not masked.
enum HandoverNote {
    /// `causes` gives one likely cause per failed project (name, cause); when it holds any, it replaces the single `cause`.
    static func text(failed: [String], waiting: [String], building: [String], asOf: String, cause: String? = nil,
                     causes: [(name: String, cause: String)] = [], incidents: [String] = []) -> String {
        func line(_ title: String, _ names: [String]) -> String? {
            names.isEmpty ? nil : title + ": " + names.prefix(10).joined(separator: ", ") + (names.count > 10 ? " " + L("and \(names.count - 10) more", "und \(names.count - 10) weitere") : "")
        }
        let parts = [line(L("Failed", "Fehlgeschlagen"), failed), line(L("Waiting", "Wartend"), waiting), line(L("Building", "Baut"), building)].compactMap { $0 }
        let each = causes.filter { !$0.cause.isEmpty }.map { "\($0.name): \($0.cause)" }
        let causeText = each.isEmpty ? (cause.map { "\n" + L("Likely cause: \($0)", "Wahrscheinliche Ursache: \($0)") } ?? "")
            : "\n" + L("Likely causes:", "Wahrscheinliche Ursachen:") + "\n" + each.joined(separator: "\n")
        var body = parts.isEmpty && incidents.isEmpty ? L("Nothing is open.", "Nichts ist offen.") : parts.joined(separator: "\n") + causeText
        if !incidents.isEmpty { body = L("Open incidents:", "Offene Vorfälle:") + "\n" + incidents.map { "- " + $0 }.joined(separator: "\n") + (parts.isEmpty ? "" : "\n" + body) }
        return L("Hand-over (as of \(asOf))", "Übergabe (Stand \(asOf))") + "\n" + body
    }
    /// "shop · SEV2 · 25 min" per open incident, for the next person on call; no names when they are hidden.
    static func incidentLines(_ open: [Incident], hideNames: Bool, now: Date = Date()) -> [String] {
        open.map { i in [hideNames ? L("a project", "ein Projekt") : i.name, i.severity?.label, Incident.minutes(i.duration(now: now))].compactMap { $0 }.joined(separator: " · ") }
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
    /// The news per version, newest last: kept here so the page needs no edit with each release.
    static var all: [(version: String, text: String)] {
        [("0.17.1", L("Notification history, evening summary, a note when a project waits over a day, name filter in the widget, this page.",
                      "Mitteilungsverlauf, Abendbericht, Hinweis wenn ein Projekt über einen Tag wartet, Namensfilter im Widget, diese Seite."))]
    }
    /// What to show for `current`: the news of every version after `seen` up to `current`; without `seen`, the newest version's news
    /// up to `current`. Empty when nothing is new.
    static func items(for current: String, seen: String? = nil, from list: [(version: String, text: String)]? = nil) -> [String] {
        let list = list ?? all
        let upTo = list.filter { newer(current, than: $0.version) || $0.version == current }
        if let seen { return upTo.filter { newer($0.version, than: seen) }.map(\.text) }
        guard let last = upTo.map(\.version).max(by: { newer($1, than: $0) }) else { return [] }
        return upTo.filter { $0.version == last }.map(\.text)
    }
    /// A line about security (keys, Face ID, the keychain, masking ...): marked with a shield, so admins see it at once
    /// (IDEEN-74 1115). The same words as the security feed on the website (scripts/build-docs.py, SECURITY_RE), in both languages.
    static func isSecurity(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(security|secur\w*|sicherheit\w*|keychain|schlüsselbund|secret\w*|geheim\w*|token\w*|vulnerab\w*|schwachstelle\w*|CVE-\d+|leak\w*|mask\w*|maskiert\w*|passcode|code-sperre|Face ID|jailbr\w*|signature|signatur\w*|signed|signiert\w*)\b"#,
                   options: .regularExpression) != nil
    }
    /// "0.17.10" is newer than "0.17.9": numbers compared part by part.
    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }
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
    /// The years the histories reach into, newest first, always with `current`: the review's year picker.
    static func years(_ records: [DeployRecord], current: Int, calendar: Calendar = .current) -> [Int] {
        Array(Set(records.compactMap { ($0.finishedAt ?? $0.at).map { calendar.component(.year, from: $0) } } + [current])).sorted(by: >)
    }
    /// Failed and counted deploys of one host, for "3 of 25" next to the share.
    static func counts(_ rs: [DeployRecord]) -> (failed: Int, all: Int) {
        let f = rs.filter(\.failed).count, g = rs.filter { $0.reusable || $0.current }.count
        return (f, f + g)
    }
    /// Failure share per host, 0...1; hosts without any deploy are left out.
    static func rates(_ byHost: [String: [DeployRecord]]) -> [(host: String, rate: Double)] {
        byHost.compactMap { host, rs in
            let f = rs.filter(\.failed).count, g = rs.filter { $0.reusable || $0.current }.count
            return f + g == 0 ? nil : (host, Double(f) / Double(f + g))
        }.sorted { ($0.rate, $1.host) > ($1.rate, $0.host) }
    }
}
