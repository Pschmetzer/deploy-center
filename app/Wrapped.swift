// Deploy Center — The year in deploys (`deploys wrapped`, lib/x-wrapped.sh): from the journal, how many deploys went
// live, the project shipped most, the busiest day and month, the fastest and slowest build and the longest run without
// a failure. The journal's Markdown menu copies it. Pure; the same rules as the CLI.

import Foundation

struct YearInDeploys {
    var year: Int
    var live = 0, started = 0, failed = 0, rollbacks = 0, projects = 0
    var topProject: (name: String, n: Int)?
    var busiestDay: (day: String, n: Int)?
    var busiestMonth: (month: String, n: Int)?
    var fastest: (name: String, seconds: Int, day: String)?
    var slowest: (name: String, seconds: Int, day: String)?
    var buildHours = 0.0
    var longestRun = 0
}

enum Wrapped {
    /// The most common key, ties by name. Pure.
    private static func top(_ keys: [String]) -> (String, Int)? {
        Dictionary(keys.map { ($0, 1) }, uniquingKeysWith: +).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first.map { ($0.key, $0.value) }
    }

    /// A start from a terminal that no later line of that project on that host says the end of. Pure.
    private static func isOpenStart(_ s: JournalEntry, in entries: [JournalEntry]) -> Bool {
        guard s.result == "other", s.platform != "cli", s.detail?.hasPrefix("Started") == true else { return false }
        let host = s.platform.lowercased(), until = s.at.addingTimeInterval(7200)
        return !entries.contains { o in
            guard ["live", "forced", "failed", "cancelled", "rollback"].contains(o.result), o.name == s.name,
                  o.at >= s.at, o.at <= until else { return false }
            let other = o.platform.lowercased()
            return other.hasPrefix(host) || host.hasPrefix(other)
        }
    }

    /// The year's figures from journal entries. `calendar` decides the year and the dates (this Mac's by default). Pure.
    static func compute(_ entries: [JournalEntry], year: Int, calendar: Calendar = .current) -> YearInDeploys {
        var formatters: [String: DateFormatter] = [:]
        let fmt: (Date, String) -> String = { d, f in
            let df = formatters[f] ?? {
                let df = DateFormatter(); df.calendar = calendar; df.timeZone = calendar.timeZone
                df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = f; return df
            }()
            formatters[f] = df
            return df.string(from: d)
        }
        // "cli … live" is Deploy Center's own upkeep (disk, repos), never a deploy.
        let all = entries.filter { calendar.component(.year, from: $0.at) == year && !($0.platform == "cli" && $0.result == "live") }
            .sorted { $0.at < $1.at }
        let live = all.filter { $0.result == "live" || $0.result == "forced" }
        let started = all.filter { isOpenStart($0, in: all) }
        let shipped = (live + started).sorted { $0.at < $1.at }
        var w = YearInDeploys(year: year)
        w.live = live.count
        w.started = started.count
        w.failed = all.filter { $0.result == "failed" }.count
        w.rollbacks = all.filter { $0.result == "rollback" }.count
        w.projects = Set(shipped.map(\.name)).count
        w.topProject = top(shipped.map(\.name)).map { (name: $0.0, n: $0.1) }
        w.busiestDay = top(shipped.map { fmt($0.at, "yyyy-MM-dd") }).map { (day: $0.0, n: $0.1) }
        w.busiestMonth = top(shipped.map { fmt($0.at, "yyyy-MM") }).map { (month: $0.0, n: $0.1) }
        let timed = live.compactMap { e -> (String, Double, String)? in
            guard let s = e.seconds, s > 0 else { return nil }
            return (e.name, s, fmt(e.at, "yyyy-MM-dd"))
        }
        if let f = timed.min(by: { $0.1 < $1.1 }) { w.fastest = (f.0, Int(f.1.rounded()), f.2) }
        if let s = timed.max(by: { $0.1 < $1.1 }) { w.slowest = (s.0, Int(s.1.rounded()), s.2) }
        w.buildHours = (timed.map(\.1).reduce(0, +) / 3600 * 10).rounded() / 10
        var cur = 0
        for e in (shipped + all.filter { $0.result == "failed" }).sorted(by: { $0.at < $1.at }) {
            if e.result == "failed" { cur = 0 } else { cur += 1; w.longestRun = max(w.longestRun, cur) }
        }
        return w
    }

    /// "42s", "3m 05s". Pure.
    static func duration(_ s: Int) -> String { s < 60 ? "\(s)s" : String(format: "%dm %02ds", s / 60, s % 60) }

    /// The review as Markdown, names through `mask` (demo mode). Pure.
    static func markdown(_ w: YearInDeploys, mask: (String) -> String = { $0 }) -> String {
        guard w.live + w.started > 0 else { return L("No deploy went live in \(w.year).", "\(w.year) ging kein Deploy live.") }
        var l = ["## " + L("\(w.year) in deploys", "\(w.year) in Deploys"), "",
                 "- " + L("\(w.live) live across \(w.projects) projects; \(w.failed) failed, \(w.rollbacks) rollbacks",
                          "\(w.live) live in \(w.projects) Projekten; \(w.failed) fehlgeschlagen, \(w.rollbacks) Rollbacks")]
        if w.started > 0 { l.append("- " + L("\(w.started) started from a terminal, outcome not in the journal",
                                            "\(w.started) im Terminal gestartet, Ausgang nicht im Verlauf")) }
        if let t = w.topProject { l.append("- " + L("shipped most: \(mask(t.name)) (\(t.n))", "am häufigsten: \(mask(t.name)) (\(t.n))")) }
        if let d = w.busiestDay { l.append("- " + L("busiest day: \(d.day) (\(d.n))", "meiste an einem Tag: \(d.day) (\(d.n))")) }
        if let m = w.busiestMonth { l.append("- " + L("busiest month: \(m.month) (\(m.n))", "meiste in einem Monat: \(m.month) (\(m.n))")) }
        l.append("- " + L("longest run without a failure: \(w.longestRun)", "längste Serie ohne Fehler: \(w.longestRun)"))
        if w.buildHours > 0 { l.append("- " + L("build time in all: \(w.buildHours) h", "Build-Zeit gesamt: \(w.buildHours) h")) }
        if let f = w.fastest { l.append("- " + L("fastest build: \(duration(f.seconds)) (\(mask(f.name)), \(f.day))", "schnellster Build: \(duration(f.seconds)) (\(mask(f.name)), \(f.day))")) }
        if let s = w.slowest { l.append("- " + L("slowest build: \(duration(s.seconds)) (\(mask(s.name)), \(s.day))", "langsamster Build: \(duration(s.seconds)) (\(mask(s.name)), \(s.day))")) }
        return l.joined(separator: "\n")
    }
}
