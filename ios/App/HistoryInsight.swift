// Deploy Center for iPhone — More to read from a project's deploy history (IDEEN-72 "Nachträge (Detail/Deploy)").
// Pure logic (no UIKit): it counts and words what was already read; it starts and changes nothing.

import Foundation

/// The newest outage a history shows: the deploy that failed, the rollbacks sent from this iPhone and the good deploy that
/// ended it. Pure; records in any order.
enum HistoryOutage {
    enum Kind: Equatable { case failed, rollback, green }
    struct Step: Equatable { let kind: Kind; let at: Date; let sha: String? }

    private static func good(_ r: DeployRecord) -> Bool { ["ready", "live", "deactivated"].contains(r.state.lowercased()) }

    /// nil without a failed deploy. A run of failures counts from its first one.
    static func steps(_ records: [DeployRecord], rollbacks: [Date]) -> [Step]? {
        let sorted = records.filter { $0.at != nil && ($0.failed || good($0)) }.sorted { $0.at! < $1.at! }
        guard var i = sorted.lastIndex(where: \.failed) else { return nil }
        let end = sorted[(i + 1)...].first
        while i > 0 && sorted[i - 1].failed { i -= 1 }
        let start = sorted[i].at!
        var out = [Step(kind: .failed, at: start, sha: sorted[i].sha)]
        let until = end?.at ?? .distantFuture
        out += rollbacks.filter { $0 > start && $0 < until }.sorted().map { Step(kind: .rollback, at: $0, sha: nil) }
        if let end { out.append(Step(kind: .green, at: end.finishedAt ?? end.at!, sha: end.sha)) }
        return out
    }

    /// A failed deploy that was answered with a rollback before the next good one.
    static func rolledBack(_ r: DeployRecord, in records: [DeployRecord], rollbacks: [Date]) -> Bool {
        guard r.failed, let at = r.at else { return false }
        let next = records.filter { good($0) && ($0.at ?? .distantPast) > at }.compactMap(\.at).min() ?? .distantFuture
        return rollbacks.contains { $0 > at && $0 < next }
    }
}

enum HistoryInsight {
    /// "a1b2c3d “Fix the header”, from Dec 3, 2:05 PM (3 days ago)"; without a commit "the deploy from Dec 3, 2:05 PM".
    static func describe(_ t: RollbackTarget, now: Date = Date()) -> String {
        let when = t.at.map { d in
            d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale))
                + " (" + d.formatted(Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide, locale: appLocale)) + ")"
        }
        guard let sha = t.sha else {
            var what = when.map { L("the deploy from \($0)", "der Deploy vom \($0)") } ?? L("the deploy before", "der Deploy davor")
            if let m = t.title, !m.isEmpty { what += L(" “\(m)”", " „\(m)“") }
            return L("The previous deploy goes live again: \(what).", "Der vorige Deploy geht wieder live: \(what).")
        }
        var what = String(sha.prefix(7))
        if let m = t.title, !m.isEmpty { what += L(" “\(m)”", " „\(m)“") }
        if let when { what += L(", from ", ", vom ") + when }
        return L("The previous deploy goes live again: \(what).", "Der vorige Deploy geht wieder live: \(what).")
    }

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
        if s.ok >= 3 { return L("\(s.ok) successful in a row", "\(s.ok) erfolgreich in Folge") }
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

    /// The weekday's name (1 = Sunday … 7 = Saturday) in the app's language; nil outside 1…7.
    static func weekdayName(_ day: Int, german: Bool = appIsGerman) -> String? {
        let en = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let de = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
        guard (1...7).contains(day) else { return nil }
        return (german ? de : en)[day - 1]
    }

    /// Search by commit title, commit, deploy id or state (the host's word and the app's, "fehlgeschlagen" too).
    /// Several words must all be found, each anywhere: "fix login" finds "Fix the login form".
    static func search(_ records: [DeployRecord], _ q: String) -> [DeployRecord] {
        let words = q.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return records }
        return records.filter { r in
            words.allSatisfy { w in
                (r.title ?? "").localizedCaseInsensitiveContains(w) || (r.sha ?? "").lowercased().hasPrefix(w) || r.id.lowercased().hasPrefix(w)
                    || r.state.localizedCaseInsensitiveContains(w) || PhoneProject.stateWord(r.state).localizedCaseInsensitiveContains(w)
            }
        }
    }

    /// One block per calendar day, newest first.
    static func days(_ records: [DeployRecord], calendar: Calendar = .current) -> [(day: Date, items: [DeployRecord])] {
        let withDate = records.filter { $0.at != nil }
        let g = Dictionary(grouping: withDate) { calendar.startOfDay(for: $0.at!) }
        return g.keys.sorted(by: >).map { ($0, g[$0]!.sorted { $0.at! > $1.at! }) }
    }

    /// A block of the history: one calendar day, or (`day` nil, last) the deploys without a time.
    struct Day: Equatable {
        let day: Date?
        let items: [DeployRecord]
        var failed: Int { items.filter(\.failed).count }
        var ok: Int { items.filter(HistoryInsight.isOK).count }
    }
    static var undatedTitle: String { L("Unknown date", "Ohne Datum") }

    /// Like `days`, with the counts per day and the deploys without a time in a block of their own at the end.
    static func dayGroups(_ records: [DeployRecord], calendar: Calendar = .current) -> [Day] {
        var out = days(records, calendar: calendar).map { Day(day: $0.day, items: $0.items) }
        let undated = records.filter { $0.at == nil }
        if !undated.isEmpty { out.append(Day(day: nil, items: undated)) }
        return out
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

    /// The message of the "Make this deploy live again?" dialog: what goes live (a long title shortened), how it is
    /// confirmed, how many newer deploys stop being live, and a warning for a target older than 30 days.
    static func rollbackMessage(records: [DeployRecord]?, target: DeployRecord, unlock: String, now: Date = Date()) -> String {
        var title = target.title.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if title.count > 60 { title = String(title.prefix(59)).trimmingCharacters(in: .whitespaces) + "…" }
        var out = (title.isEmpty ? L("This deploy", "Dieser Deploy") : L("\"\(title)\"", "„\(title)“"))
            + L(" goes live again. Asks for \(unlock).", " geht wieder live. Fragt nach \(unlock).")
        if let n = records.flatMap({ rollbackSpan($0, target: target.id) }), n > 0 {
            out += " " + plural(n, ("newer deploy is then no longer live.", "neuerer Deploy ist dann nicht mehr live."), ("newer deploys are then no longer live.", "neuere Deploys sind dann nicht mehr live."))
        }
        if oldTarget(target, now: now) {
            out += L(" It is more than 30 days old: check the database and the APIs it uses.", " Er ist über 30 Tage alt: Datenbank und genutzte Schnittstellen prüfen.")
        }
        return out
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

    /// "Error", "TypeError", "failed", npm's "ERR!" and git's "fatal:", but not "0 errors", "no errors found" or a file
    /// name like "error-boundary.tsx".
    private static let errorLine = try? NSRegularExpression(pattern: #"(?i)(?<!\b0 )(?<!\bno )(?:(?<![./_-])errors?(?![\w-]|\.\w)|\bfailed\b)|\berr!|\bfatal:"#)
    private static let warningLine = try? NSRegularExpression(pattern: #"(?i)(?<!\b0 )(?<!\bno )\bwarn(?:ing)?s?\b"#)
    private static func has(_ r: NSRegularExpression?, _ s: String) -> Bool {
        r?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Counts in a build log: lines that look like errors or warnings.
    static func logCounts(_ lines: [String]) -> (errors: Int, warnings: Int) {
        var e = 0, w = 0
        for l in lines {
            if has(errorLine, l) { e += 1 } else if has(warningLine, l) { w += 1 }
        }
        return (e, w)
    }

    /// "2 error lines, 1 warning line"; nil when there are none.
    static func logCountText(_ c: (errors: Int, warnings: Int)) -> String? {
        var parts: [String] = []
        if c.errors > 0 { parts.append(plural(c.errors, ("error line", "Fehlerzeile"), ("error lines", "Fehlerzeilen"))) }
        if c.warnings > 0 { parts.append(plural(c.warnings, ("warning line", "Warnzeile"), ("warning lines", "Warnzeilen"))) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Variables changed in the last 7 days: a frequent cause of "it worked before".
    static func recentEnvChanges(_ names: [EnvName], now: Date = Date()) -> [String] {
        names.filter { ($0.changed.map { now.timeIntervalSince($0) < 7 * 86_400 }) ?? false }.map(\.name)
    }

    /// Variables changed after `date`, e.g. since the last deploy that went live: "what changed since it worked".
    static func envChangedSince(_ names: [EnvName], _ date: Date) -> [String] {
        names.filter { ($0.changed.map { $0 > date }) ?? false }.map(\.name)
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

    /// <shown> without the lines of the dependency install after its first one; <keep> stays.
    static func folded(_ shown: [Int], _ lines: [String], keep: Int?) -> [Int] {
        guard let s = sections(lines).first(where: { $0.kind == .install }) else { return shown }
        return shown.filter { $0 <= s.start || $0 >= s.end || $0 == keep }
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
    /// Co-authors of a commit ("Co-authored-by:") count like its author.
    var authors: [String] {
        let names = commits.flatMap { c in [c.author] + (c.coAuthors ?? []).filter { $0 != c.author } }
        return Dictionary(grouping: names, by: { $0 }).sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }.map(\.key)
    }
}
