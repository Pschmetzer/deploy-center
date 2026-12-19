// Deploy Center for iPhone — More to read from a project's deploy history (IDEEN-72 "Nachträge (Detail/Deploy)").
// Pure logic (no UIKit): it counts and words what was already read; it starts and changes nothing.

import Foundation

enum HistoryInsight {
    private static let ok = ["ready", "live", "deactivated"]
    private static func isOK(_ r: DeployRecord) -> Bool { ok.contains(r.state.lowercased()) }

    /// Newest first. How many finished deploys in a row went the same way at the top: (successes, failures). One of them is 0.
    static func streak(_ records: [DeployRecord]) -> (ok: Int, failed: Int) {
        let done = records.filter { isOK($0) || $0.failed }
        guard let first = done.first else { return (0, 0) }
        let n = done.prefix { isOK($0) == isOK(first) }.count
        return isOK(first) ? (n, 0) : (0, n)
    }

    static func streakText(_ records: [DeployRecord]) -> String? {
        let s = streak(records)
        if s.failed >= 2 { return L("\(s.failed) failed in a row", "\(s.failed) Fehlschläge in Folge") }
        if s.ok >= 3 { return L("\(s.ok) in a row without a failure", "\(s.ok) in Folge ohne Fehler") }
        return nil
    }

    /// The fastest and slowest finished build, in seconds.
    static func extremes(_ records: [DeployRecord]) -> (fastest: TimeInterval, slowest: TimeInterval)? {
        let d = records.filter(isOK).compactMap { r -> TimeInterval? in
            guard let a = r.at, let b = r.finishedAt else { return nil }
            let t = b.timeIntervalSince(a); return t >= 5 ? t : nil
        }
        guard let lo = d.min(), let hi = d.max(), d.count >= 2 else { return nil }
        return (lo, hi)
    }

    /// The weekday (1 = Sunday … 7 = Saturday) with the most deploys, when there are at least four deploys.
    static func busiestWeekday(_ records: [DeployRecord], calendar: Calendar = .current) -> Int? {
        let days = records.compactMap { $0.at }.map { calendar.component(.weekday, from: $0) }
        guard days.count >= 4 else { return nil }
        let counts = Dictionary(grouping: days, by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }), top.value >= 2, counts.values.filter({ $0 == top.value }).count == 1 else { return nil }
        return top.key
    }

    /// Search by commit title, commit or state word.
    static func search(_ records: [DeployRecord], _ q: String) -> [DeployRecord] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return records }
        return records.filter { ($0.title ?? "").localizedCaseInsensitiveContains(t) || ($0.sha ?? "").lowercased().hasPrefix(t.lowercased()) || $0.state.localizedCaseInsensitiveContains(t) }
    }

    /// One block per calendar day, newest first.
    static func days(_ records: [DeployRecord], calendar: Calendar = .current) -> [(day: Date, items: [DeployRecord])] {
        let withDate = records.filter { $0.at != nil }
        let g = Dictionary(grouping: withDate) { calendar.startOfDay(for: $0.at!) }
        return g.keys.sorted(by: >).map { ($0, g[$0]!.sorted { $0.at! > $1.at! }) }
    }

    /// How many deploys a rollback to `target` leaves behind: the ones newer than it in the list.
    static func rollbackSpan(_ records: [DeployRecord], target: String) -> Int? {
        guard let i = records.firstIndex(where: { $0.id == target }) else { return nil }
        return records[..<i].filter { isOK($0) || $0.failed }.count
    }

    /// A target older than 30 days probably runs against a database or an API that has moved on.
    static func oldTarget(_ r: DeployRecord, now: Date = Date()) -> Bool {
        guard let a = r.at else { return false }
        return now.timeIntervalSince(a) > 30 * 86_400
    }

    /// A soft hint for Friday afternoon and weekends: a deploy then is watched by fewer people.
    static func timeHint(now: Date = Date(), calendar: Calendar = .current) -> String? {
        let c = calendar.dateComponents([.weekday, .hour], from: now)
        guard let wd = c.weekday, let h = c.hour else { return nil }
        if wd == 1 || wd == 7 { return L("It is the weekend: fewer people will notice a problem.", "Es ist Wochenende: ein Problem fällt weniger Leuten auf.") }
        if wd == 6 && h >= 16 { return L("It is Friday afternoon: a problem may wait until Monday.", "Es ist Freitagnachmittag: ein Problem kann bis Montag liegen bleiben.") }
        return nil
    }

    /// Remaining time of a running build against the usual time: "about 2 min left", "taking longer than usual".
    static func remaining(elapsed: TimeInterval, typical: TimeInterval?) -> String? {
        guard let typical, typical > 0 else { return nil }
        if elapsed > typical * 1.5 { return L("taking longer than usual", "dauert länger als üblich") }
        let left = max(typical - elapsed, 0)
        return left < 15 ? L("almost done", "gleich fertig") : L("about \(DeployStats.duration(left)) left", "noch etwa \(DeployStats.duration(left))")
    }

    /// Counts in a build log: lines that look like errors or warnings.
    static func logCounts(_ lines: [String]) -> (errors: Int, warnings: Int) {
        var e = 0, w = 0
        for l in lines {
            let t = l.lowercased()
            if t.contains("error") || t.contains("failed") { e += 1 } else if t.contains("warn") { w += 1 }
        }
        return (e, w)
    }

    /// Variables changed in the last 7 days: a frequent cause of "it worked before".
    static func recentEnvChanges(_ names: [EnvName], now: Date = Date()) -> [String] {
        names.filter { ($0.changed.map { now.timeIntervalSince($0) < 7 * 86_400 }) ?? false }.map(\.name)
    }
}

/// The parts of a build log (IDEEN-73 49): where cloning, installing, building and deploying start, from the lines
/// Vercel and Render print. Each part is named once, at its first line, and runs to the next part; a log with none of
/// these lines has no parts.
enum LogSections {
    enum Kind: String, Equatable { case clone, install, build, deploy }
    struct Section: Equatable { let kind: Kind; let start: Int; let end: Int }   // end: the first line after it

    static func kind(of line: String) -> Kind? {
        let t = line.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("cloning ") || t.hasPrefix("==> cloning ") { return .clone }
        if t.hasPrefix("running \"install\"") || t.hasPrefix("installing dependencies") { return .install }
        if t.hasPrefix("running \"") || t.hasPrefix("==> running build command") { return .build }
        if t.hasPrefix("deploying outputs") || t.hasPrefix("==> uploading build") || t.hasPrefix("==> deploying") { return .deploy }
        return nil
    }

    static func sections(_ lines: [String]) -> [Section] {
        var starts: [(kind: Kind, at: Int)] = []
        for (i, l) in lines.enumerated() {
            if let k = kind(of: l), !starts.contains(where: { $0.kind == k }) { starts.append((k, i)) }
        }
        return starts.indices.map { j in
            Section(kind: starts[j].kind, start: starts[j].at, end: j + 1 < starts.count ? starts[j + 1].at : lines.count)
        }
    }
}

extension PendingInfo {
    /// The people behind the waiting commits, by number of commits.
    var authors: [String] {
        Dictionary(grouping: commits, by: \.author).sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }.map(\.key)
    }
}
