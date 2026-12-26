// Deploy Center for iPhone — Costs, budgets and cost centers from the Mac's phone feed (IDEEN-74 M): the trend of a week
// against the one before, the month-end forecast (the same formula as `deploys forecast`, shared cases in
// ios/Tests/fixtures/cost-forecast), the cost per deploy, the dearest failure, a day far above the usual, budget steps
// once a month, cost centers with their share, a CSV and a text for the controller, the age of the numbers. Only reads
// and counts; a value that is negative, NaN or infinite is dropped, and unknown stays unknown (nil), never 0.
// Foundation only.

import Foundation

enum CostLogic {
    // MARK: Clean numbers (989)

    /// A price that can be shown: finite and not negative; anything else is unknown.
    static func clean(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v >= 0 else { return nil }
        return v
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    // MARK: Trend (944)

    enum Trend: Equatable { case new, same, up(Int), down(Int) }

    /// The change from <before> to <now>: "new" from 0 to more, "same" within 5 %; nil when either is unknown or both are 0.
    static func trend(now: Double?, before: Double?) -> Trend? {
        guard let n = clean(now), let b = clean(before) else { return nil }
        if b == 0 { return n == 0 ? nil : .new }
        let pct = Int(((n - b) / b * 100).rounded())
        if abs(pct) < 5 { return .same }
        return pct > 0 ? .up(pct) : .down(-pct)
    }

    static func says(_ t: Trend) -> String {
        switch t {
        case .new: return L("new", "neu")
        case .same: return "→"
        case .up(let p): return "↑ \(p) %"
        case .down(let p): return "↓ \(p) %"
        }
    }

    /// The last 7 days against the 7 before them, from the feed's 14 days; nil when a day is unknown.
    static func week(_ perDay: [Double?]?) -> (now: Double, before: Double)? {
        guard let d = perDay, d.count == 14 else { return nil }
        let v = d.map(clean)
        guard v.allSatisfy({ $0 != nil }) else { return nil }
        let x = v.compactMap { $0 }
        return (round2(x[7...].reduce(0, +)), round2(x[..<7].reduce(0, +)))
    }

    // MARK: Forecast (951, 952)

    struct Forecast: Equatable {
        var day: Int
        var daysInMonth: Int
        var projected: Double?
        var uncertain: Bool
        var warning: String?       // "over", "near" or nil
        var reachedOn: String?     // "2026-02-20": the day the limit is reached at this pace
    }

    /// Where the month ends at the pace so far (UTC days, as `deploys forecast`): spent / complete days × days of the month.
    static func forecast(spent: Double?, limit: Double?, now: Date, warn: Double = 80) -> Forecast {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let day = cal.component(.day, from: now)
        let dim = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        let s = clean(spent), l = clean(limit)
        // The spend covers the complete days up to yesterday, so the 1st has nothing to project from.
        let cov = day - 1
        let proj = cov > 0 ? s.map { round2($0 / Double(cov) * Double(dim)) } : nil
        var reach: String?
        if let l, let s, let p = proj, p > l, s > 0 {
            let rd = min(Int((l * Double(cov) / s).rounded(.up)), dim)
            var c = cal.dateComponents([.year, .month], from: now); c.day = rd; c.hour = 12
            if let d = cal.date(from: c) { reach = String(format: "%04d-%02d-%02d", cal.component(.year, from: d), cal.component(.month, from: d), rd) }
        }
        let warning: String? = {
            guard let l, let p = proj else { return nil }
            return p > l ? "over" : p >= l * warn / 100 ? "near" : nil
        }()
        return Forecast(day: day, daysInMonth: dim, projected: proj, uncertain: day <= 3, warning: warning, reachedOn: reach)
    }

    // MARK: Per project (942, 953, 955)

    /// The average cost of one deploy; nil when unknown or without deploys.
    static func perDeploy(usd: Double?, builds: Int?) -> Double? {
        guard let u = clean(usd), let b = builds, b > 0 else { return nil }
        return round2(u / Double(b))
    }

    /// The project whose failed builds cost the most this week; nil when none cost anything (or nothing is priced).
    static func dearestFailure(_ top: [PhoneFeed.CostTop]?) -> PhoneFeed.CostTop? {
        (top ?? []).filter { (clean($0.failedUsd) ?? 0) > 0 && $0.name != nil }.max { ($0.failedUsd ?? 0) < ($1.failedUsd ?? 0) }
    }

    // MARK: Money (958)

    /// "$12.50" or "12,50 $" as the device's language writes it, in the feed's currency (USD when it says none).
    static func money(_ v: Double, currency: String?, locale: Locale = .current, digits: Int? = nil) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency; f.locale = locale
        f.currencyCode = (currency?.count == 3 ? currency : nil) ?? "USD"
        f.maximumFractionDigits = digits ?? (v >= 100 ? 0 : 2)
        f.minimumFractionDigits = digits ?? (v >= 100 ? 0 : 2)
        return f.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)
    }

    // MARK: Budget (950, 984, 986)

    /// 0, 50, 80 or 100: the step the month's budget has reached.
    static func budgetStep(percent: Double?) -> Int {
        guard let p = clean(percent) else { return 0 }
        return [100, 80, 50].first { p >= Double($0) } ?? 0
    }

    /// The note id of a step, with the month: each step is told once a month, and a new month starts again.
    static func budgetNoteId(percent: Double?, now: Date, calendar: Calendar = .current) -> String? {
        let s = budgetStep(percent: percent)
        guard s > 0 else { return nil }
        let c = calendar.dateComponents([.year, .month], from: now)
        return String(format: "budget:%04d-%02d:%d", c.year ?? 0, c.month ?? 0, s)
    }

    static func budgetNote(percent: Double?) -> String? {
        switch budgetStep(percent: percent) {
        case 100: return L("The monthly budget is used up", "Das Monatsbudget ist aufgebraucht")
        case 80, 50: let p = Int((percent ?? 0).rounded()); return L("\(p) % of the monthly budget used", "\(p) % des Monatsbudgets verbraucht")
        default: return nil
        }
    }

    enum Light: String { case green, yellow, red }

    /// A project's line: red at or over it, yellow from 80 %; nil when unknown.
    static func light(percent: Double?) -> Light? {
        guard let p = clean(percent) else { return nil }
        return p >= 100 ? .red : p >= 80 ? .yellow : .green
    }

    /// The line for the deploy question: from 95 % of the budget.
    static func budgetHint(percent: Double?) -> String? {
        guard let p = clean(percent), p >= 95 else { return nil }
        let n = Int(p.rounded())
        return L("Budget \(n) % used: this deploy costs more.", "Budget zu \(n) % verbraucht: dieser Deploy kostet weiter.")
    }

    // MARK: Cost centers (945, 946, 947, 962, 963, 965)

    /// The project's cost center by the Mac's cost-centers.json: the exact name, else the longest prefix with "*" (shop-*).
    /// The same rule as `deploys cost-centers`.
    static func center(_ name: String, in map: [String: String]?) -> String? {
        guard let m = map, !m.isEmpty else { return nil }
        if let c = m[name] { return c }
        return m.filter { $0.key.hasSuffix("*") && name.hasPrefix(String($0.key.dropLast())) }
            .max { $0.key.count < $1.key.count || ($0.key.count == $1.key.count && $0.key > $1.key) }?.value
    }

    struct CenterRow: Equatable { var center: String; var usd: Double; var share: Int; var projects: [String] }

    /// The dearest projects grouped by cost center ("(none)" without one), dearest first, each with its share in whole
    /// percent that add up to 100 (largest remainder). Projects without a price are left out.
    static func centers(_ top: [PhoneFeed.CostTop]?) -> [CenterRow] {
        var by: [String: (Double, [String])] = [:]
        for t in top ?? [] {
            guard let n = t.name, let u = clean(t.usd) else { continue }
            let c = t.center ?? "(none)"
            by[c, default: (0, [])].0 += u
            by[c, default: (0, [])].1.append(n)
        }
        let total = by.values.reduce(0) { $0 + $1.0 }
        var rows = by.map { CenterRow(center: $0.key, usd: round2($0.value.0), share: 0, projects: $0.value.1.sorted()) }
            .sorted { $0.usd != $1.usd ? $0.usd > $1.usd : $0.center < $1.center }
        guard total > 0 else { return rows }
        let exact = rows.map { $0.usd / total * 100 }
        var shares = exact.map { Int($0) }
        let order = exact.indices.sorted { (exact[$0] - Double(shares[$0])) > (exact[$1] - Double(shares[$1])) }
        for i in order.prefix(max(0, 100 - shares.reduce(0, +))) { shares[i] += 1 }
        for i in rows.indices { rows[i].share = shares[i] }
        return rows
    }

    /// A cell for a spreadsheet: quoted, and a leading = + - @ defused (as `deploys cost-centers --csv`).
    static func cell(_ s: String) -> String {
        let t = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
        return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// project,center,days,usd: the dearest projects of the feed, for the controller (962). Unknown costs stay empty.
    static func csv(_ top: [PhoneFeed.CostTop]?, days: Int = 7) -> String {
        var out = ["project,center,days,usd"]
        for t in top ?? [] {
            guard let n = t.name else { continue }
            out.append([cell(n), cell(t.center ?? ""), String(days), clean(t.usd).map { String(format: "%.2f", $0) } ?? ""].joined(separator: ","))
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// The text to share: build costs per cost center with their share (963, 965).
    static func centerReport(_ rows: [CenterRow], days: Int = 7, currency: String? = "USD", locale: Locale = .current) -> String {
        var lines = [L("Build costs per cost center, last \(days) days", "Build-Kosten je Kostenstelle, letzte \(days) Tage")]
        if rows.isEmpty { lines.append(L("No priced builds.", "Keine Builds mit Preis.")) }
        for r in rows {
            let m = money(r.usd, currency: currency, locale: locale), s = r.share, p = r.projects.joined(separator: ", ")
            lines.append("• \(r.center): \(m) (\(s) %) – \(p)")
        }
        lines.append(L("Estimate from build minutes and the price per minute set on the Mac.",
                       "Schätzung aus Build-Minuten und dem am Mac gesetzten Minutenpreis."))
        return lines.joined(separator: "\n")
    }

    // MARK: Spend limit (971)

    /// Vercel's spend management as words: paused, or how much is left before it pauses; nil without a limit.
    static func spendStatus(limit: Double?, spent: Double?, paused: Bool?, locale: Locale = .current) -> String? {
        guard let l = clean(limit) else { return nil }
        let lim = money(l, currency: "USD", locale: locale, digits: 0)
        if paused == true { return L("Paused: the spend limit of \(lim) is reached", "Pausiert: das Ausgabenlimit von \(lim) ist erreicht") }
        guard let s = clean(spent) else { return L("Pauses at \(lim)", "Pausiert ab \(lim)") }
        let left = money(max(0, l - s), currency: "USD", locale: locale, digits: 2)
        return L("Pauses at \(lim) (\(left) left)", "Pausiert ab \(lim) (noch \(left))")
    }

    // MARK: A day far above the usual (975, 976)

    /// The last day's cost as a multiple of the median of the days before it (at most 14, at least 3 known values above 0
    /// in the median); nil when it is not at least <factor> times the median, or too little is known.
    static func spike(_ perDay: [Double?]?, factor: Double = 3) -> Double? {
        guard let d = perDay, let last = d.last.flatMap(clean) else { return nil }
        let before = d.dropLast().suffix(14).compactMap(clean)
        guard before.count >= 3 else { return nil }
        let s = before.sorted(), m = s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        guard m > 0, last >= factor * m else { return nil }
        return (last / m * 10).rounded() / 10
    }

    static func spikeNote(_ ratio: Double) -> String {
        let r = String(format: "%.1f", ratio)
        return L("Builds cost \(r)× the usual today", "Builds kosten heute das \(r)-fache des Üblichen")
    }

    // MARK: Routine (961, 974, 981, 987)

    /// Yesterday's build cost for the morning note; nil when unknown.
    /// `shownAt`: when the note is read. Only a feed of that very day knows what its "yesterday" was.
    static func yesterday(_ f: PhoneFeed, shownAt: Date, timeZone: TimeZone = .current) -> String? {
        guard f.today(at: shownAt, timeZone: timeZone) != nil, let d = f.costs?.perDayUsd, d.count >= 2, let v = clean(d[d.count - 2]) else { return nil }
        let m = money(v, currency: f.costs?.currency)
        return L("Builds yesterday: \(m)", "Builds gestern: \(m)")
    }

    /// Today's build cost for the evening note; nil when unknown or the feed is not of the day it is read.
    static func today(_ f: PhoneFeed, shownAt: Date, timeZone: TimeZone = .current) -> String? {
        guard f.today(at: shownAt, timeZone: timeZone) != nil, let last = f.costs?.perDayUsd?.last, let v = clean(last) else { return nil }
        let m = money(v, currency: f.costs?.currency)
        return L("Builds today: \(m)", "Builds heute: \(m)")
    }

    /// The last day of the month: time for the admin to look at the bill.
    static func monthEnd(_ now: Date, calendar: Calendar = .current) -> Bool {
        guard let next = calendar.date(byAdding: .day, value: 1, to: now) else { return false }
        return calendar.component(.month, from: next) != calendar.component(.month, from: now)
    }

    /// What one project's builds of the last 30 days cost, from the Mac's feed; nil when the feed is old, the Mac does
    /// not know the project (the list holds 100) or its host has no price.
    static func projectMonth(_ f: PhoneFeed, platform: String, name: String, now: Date = Date(), locale: Locale = .current) -> String? {
        guard f.fresh(now: now), let p = f.costs?.projects30?.first(where: { $0.name == name && $0.platform == platform }),
              let usd = clean(p.usd), let builds = p.builds, builds > 0 else { return nil }
        let m = money(usd, currency: f.costs?.currency, locale: locale)
        let n = plural(builds, ("build", "Build"), ("builds", "Builds"))
        return L("Builds, last 30 days: \(m) (\(n))", "Builds, letzte 30 Tage: \(m) (\(n))")
    }

    static let monthEndNote = L("Month end: check the hosts' bills", "Monatsende: Rechnungen der Hosts prüfen")

    /// Where saving is likely: failed builds take a fifth of the minutes, or one project more than half of the cost.
    static func tips(_ f: PhoneFeed) -> [String] {
        var out: [String] = []
        if let fm = clean(f.costs?.failedMinutes), let m = clean(f.costs?.minutes), m > 0, fm / m >= 0.2 {
            let p = Int((fm / m * 100).rounded())
            out.append(L("\(p) % of the build minutes went into failed builds: fix the most frequent error first.",
                         "\(p) % der Build-Minuten gingen in fehlgeschlagene Builds: zuerst den häufigsten Fehler beheben."))
        }
        let top = (f.costs?.top ?? []).compactMap { t in clean(t.usd).map { (t.name ?? "", $0) } }
        let total = top.reduce(0) { $0 + $1.1 }
        if let big = top.max(by: { $0.1 < $1.1 }), total > 0, top.count > 1, big.1 / total > 0.5, !big.0.isEmpty {
            let n = big.0
            out.append(L("\(n) costs more than half: turn off auto-deploy or skip builds that change nothing (Ignored Build Step).",
                         "\(n) kostet mehr als die Hälfte: Auto-Deploy aus oder Builds ohne Änderung überspringen (Ignored Build Step)."))
        }
        return out
    }

    /// "as of the Mac 3 h ago" for the cost numbers; nil when the feed has no time.
    static func age(_ asOf: Date?, now: Date = Date()) -> String? {
        guard let a = asOf else { return nil }
        let m = max(0, Int(now.timeIntervalSince(a) / 60))
        if m < 2 { return L("as of the Mac just now", "Stand vom Mac gerade eben") }
        if m < 120 { return L("as of the Mac \(m) min ago", "Stand vom Mac vor \(m) Min.") }
        let h = m / 60
        if h < 48 { return L("as of the Mac \(h) h ago", "Stand vom Mac vor \(h) Std.") }
        let d = h / 24
        return L("as of the Mac \(d) days ago", "Stand vom Mac vor \(d) Tagen")
    }
}
