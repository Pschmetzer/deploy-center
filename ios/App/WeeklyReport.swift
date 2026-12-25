// Deploy Center for iPhone — reports to share (IDEEN-74 N): the week, the month or the quarter against the period before,
// with the same sections in the same order as `deploys report` (checked by scripts/check-report-sections.py), the four
// DORA numbers over all projects with the bands of `deploys dora` (shared cases in ios/Tests/fixtures/dora-bands), build
// times p50/p90, deploys outside working hours, break glass, rollbacks, error kinds, what went live in plain words, and a
// CSV. Days are counted in the team's time zone, so everybody gets the same numbers. Names can be replaced by "Project A".
// Only reads and counts; nothing here starts anything. Foundation only.

import Foundation

enum WeeklyReport {
    /// One line of the history: a deploy that went live or failed, a rollback, or a rule passed with --force.
    struct Deploy: Equatable {
        var project: String
        var at: Date
        var failed = false
        var rollback = false
        var forced = false
        var seconds: Double? = nil      // build time
        var title: String? = nil        // pull request or commit title
        var mergedAt: Date? = nil       // when the change was merged (lead time)
        var errorKind: String? = nil    // of a failure (FailureHint)
        var platform = ""
        var owner: String? = nil
        var center: String? = nil
        var account: String? = nil
        var live: Bool { !failed && !rollback }
    }

    enum Kind: String, CaseIterable { case week, month, quarter }
    static func days(_ k: Kind) -> Int { k == .week ? 7 : k == .month ? 30 : 90 }

    struct Period: Equatable { var from: Date; var to: Date }

    /// The last <days> up to now, and the same number of days before (as `deploys report`); <days> may be any 1...366.
    static func periods(days: Int, now: Date) -> (current: Period, previous: Period) {
        let d = TimeInterval(max(1, min(days, 366)) * 86_400)
        return (Period(from: now - d, to: now), Period(from: now - 2 * d, to: now - d))
    }

    // MARK: Numbers (991, 992, 993, 1005–1013)

    struct ProjectRow: Equatable { var name: String; var deploys: Int; var failures: Int; var buildMinutes: Double }

    struct Numbers: Equatable {
        var deploys = 0
        var failures = 0
        var failureRate: Double?           // percent, one decimal; nil without any
        var buildMinutes = 0.0
        var rollbacks = 0
        var forced = 0                     // break glass (1009)
        var slowest: [Deploy] = []         // five, slowest first
        var projects: [ProjectRow] = []
        var buildP50: Double?              // seconds (1012)
        var buildP90: Double?
        var outsideHours: Double?          // share of deploys outside working hours, percent (1007)
        var errorKinds: [(kind: String, count: Int)] = []   // 1011
        static func == (a: Numbers, b: Numbers) -> Bool {
            a.deploys == b.deploys && a.failures == b.failures && a.failureRate == b.failureRate && a.buildMinutes == b.buildMinutes
                && a.rollbacks == b.rollbacks && a.forced == b.forced && a.projects == b.projects && a.slowest == b.slowest
        }
    }

    /// The deploys in <p>. <work>: working hours as minutes of the day (540...1080) in <zone>, Monday to Friday.
    static func numbers(_ all: [Deploy], in p: Period, zone: TimeZone, work: ClosedRange<Int>? = 540...1080) -> Numbers {
        let ds = all.filter { $0.at >= p.from && $0.at < p.to }
        var n = Numbers()
        n.deploys = ds.filter(\.live).count           // a deploy that went live with --force counts too
        n.failures = ds.filter(\.failed).count
        n.failureRate = n.deploys + n.failures == 0 ? nil : (Double(n.failures) * 1000 / Double(n.deploys + n.failures)).rounded() / 10
        let built = ds.filter { !$0.rollback }
        n.buildMinutes = (built.compactMap(\.seconds).filter { $0 > 0 }.reduce(0, +) / 6).rounded() / 10
        n.rollbacks = ds.filter(\.rollback).count
        n.forced = ds.filter(\.forced).count
        n.slowest = Array(ds.filter { $0.live && ($0.seconds ?? 0) > 0 }.sorted { ($0.seconds ?? 0, $1.project) > ($1.seconds ?? 0, $0.project) }.prefix(5))
        let times = built.compactMap(\.seconds).filter { $0 > 0 }
        n.buildP50 = percentile(times, 50); n.buildP90 = percentile(times, 90)
        var rows: [String: ProjectRow] = [:]
        for d in built {
            var r = rows[d.project] ?? ProjectRow(name: d.project, deploys: 0, failures: 0, buildMinutes: 0)
            if d.failed { r.failures += 1 } else { r.deploys += 1 }
            r.buildMinutes += (d.seconds ?? 0) / 60
            rows[d.project] = r
        }
        n.projects = rows.values.map { var r = $0; r.buildMinutes = (r.buildMinutes * 10).rounded() / 10; return r }
            .sorted { ($0.deploys, $0.failures, $1.name) > ($1.deploys, $1.failures, $0.name) }
        if let work {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
            let live = ds.filter(\.live)
            if !live.isEmpty {
                let out = live.filter { d in
                    let c = cal.dateComponents([.weekday, .hour, .minute], from: d.at)
                    let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                    return c.weekday == 1 || c.weekday == 7 || !work.contains(m)
                }.count
                n.outsideHours = (Double(out) * 1000 / Double(live.count)).rounded() / 10
            }
        }
        var kinds: [String: Int] = [:]
        for d in ds where d.failed { kinds[d.errorKind ?? "other", default: 0] += 1 }
        n.errorKinds = kinds.map { ($0.key, $0.value) }.sorted { ($0.count, $1.kind) > ($1.count, $0.kind) }
        return n
    }

    /// The nearest-rank percentile (1013): the value at rank ⌈p/100 × n⌉ of the sorted list; nil for an empty list.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty, p > 0, p <= 100 else { return nil }
        let s = values.sorted()
        return s[max(0, Int((p / 100 * Double(s.count)).rounded(.up)) - 1)]
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted(), c = s.count
        return c % 2 == 1 ? s[c / 2] : (s[c / 2 - 1] + s[c / 2]) / 2
    }

    // MARK: DORA over all projects (994, 995, 996)

    struct Dora: Equatable {
        var deploys: Int
        var days: Int
        var leadTime: Double?            // seconds, median merge → live
        var changeFailureRate: Double?   // percent: live deploys rolled back before the next one
        var timeToRestore: Double?       // seconds, median failed → next live of that project
        var bands: [String: String]      // frequency, leadTime, changeFailureRate, timeToRestore → elite/high/medium/low
    }

    /// The bands of the DORA report, as `deploys dora` sets them (an estimate from the journal, not a survey).
    static func bands(deploys: Int, days: Int, leadTime: Double?, changeFailureRate: Double?, timeToRestore: Double?) -> [String: String] {
        var b: [String: String] = [:]
        if deploys > 0 {
            let f = Double(deploys) / Double(max(days, 1))
            b["frequency"] = f >= 1 ? "elite" : f >= 1.0 / 7 ? "high" : f >= 1.0 / 30 ? "medium" : "low"
        }
        if let l = leadTime { b["leadTime"] = l < 86_400 ? "elite" : l < 7 * 86_400 ? "high" : l < 30 * 86_400 ? "medium" : "low" }
        if let c = changeFailureRate { b["changeFailureRate"] = c <= 5 ? "elite" : c <= 10 ? "high" : c <= 15 ? "medium" : "low" }
        if let t = timeToRestore { b["timeToRestore"] = t < 3600 ? "elite" : t < 86_400 ? "high" : t < 7 * 86_400 ? "medium" : "low" }
        return b
    }

    static func dora(_ all: [Deploy], in p: Period) -> Dora {
        let sorted = all.sorted { $0.at < $1.at }
        let inP = sorted.filter { $0.at >= p.from && $0.at < p.to }
        let live = inP.filter(\.live)
        let rolled = live.filter { d in sorted.first { $0.project == d.project && $0.at > d.at && ($0.live || $0.rollback) }?.rollback == true }.count
        let restores = inP.filter(\.failed).compactMap { f in sorted.first { $0.project == f.project && $0.at > f.at && $0.live }.map { $0.at.timeIntervalSince(f.at) } }
        let leads = live.compactMap { d in d.mergedAt.map { d.at.timeIntervalSince($0) } }.filter { $0 >= 0 }
        let days = max(1, Int((p.to.timeIntervalSince(p.from) / 86_400).rounded()))
        let lead = median(leads).map { $0.rounded() }, ttr = median(restores).map { $0.rounded() }
        let cfr = live.isEmpty ? nil : (Double(rolled) * 1000 / Double(live.count)).rounded() / 10
        return Dora(deploys: live.count, days: days, leadTime: lead, changeFailureRate: cfr, timeToRestore: ttr,
                    bands: bands(deploys: live.count, days: days, leadTime: lead, changeFailureRate: cfr, timeToRestore: ttr))
    }

    // MARK: Groups (997, 998)

    enum GroupBy: String { case owner, center, account }

    /// The numbers per owner, cost center or account ("–" for none), the most deploys first.
    static func groups(_ all: [Deploy], by g: GroupBy, in p: Period, zone: TimeZone) -> [(name: String, numbers: Numbers)] {
        let key: (Deploy) -> String = { d in (g == .owner ? d.owner : g == .center ? d.center : d.account) ?? "–" }
        return Dictionary(grouping: all, by: key).map { ($0.key, numbers($0.value, in: p, zone: zone, work: nil)) }
            .sorted { ($0.1.deploys, $1.0) > ($1.1.deploys, $0.0) }
    }

    // MARK: Names hidden (1002)

    /// "Project A", "Project B" … "Project AA" in the order of first appearance, the same name the same letter.
    static func pseudonyms(_ names: [String]) -> [String: String] {
        var out: [String: String] = [:], i = 0
        for n in names where out[n] == nil {
            var x = i, s = ""
            repeat { s = String(UnicodeScalar(UInt8(65 + x % 26))) + s; x = x / 26 - 1 } while x >= 0
            out[n] = L("Project ", "Projekt ") + s
            i += 1
        }
        return out
    }

    // MARK: Text (991, 999, 1015, 1016, 1027, 1046)

    /// The sections of the text, in order. The first seven are those of `deploys report` (scripts/check-report-sections.py).
    static let sections = ["Deploys", "Failures", "Build minutes", "Rolled back", "Saved", "Slowest builds", "Projects",
                           "DORA", "Build time", "Outside working hours", "Break glass", "Error kinds", "Went live"]

    enum Template: String, CaseIterable { case short, management, technical }

    /// ▁▂▃▄▅▆▇█ for a row of numbers, " " for nil, the highest the tallest; "" for nothing.
    static func sparkline(_ v: [Double?]) -> String {
        let blocks = Array("▁▂▃▄▅▆▇█")
        let m = v.compactMap { $0 }.max() ?? 0
        return String(v.map { x -> Character in
            guard let x else { return " " }
            guard m > 0, x > 0 else { return "▁" }
            return blocks[min(7, max(0, Int((x / m * 8).rounded(.up)) - 1))]
        })
    }

    /// Deploys per day of the period in <zone>, oldest first.
    static func perDay(_ all: [Deploy], in p: Period, zone: TimeZone) -> [Double?] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let start = cal.startOfDay(for: p.from)
        var out: [Double?] = [], day = start
        while day < p.to {
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            out.append(Double(all.filter { $0.live && $0.at >= max(day, p.from) && $0.at < min(next, p.to) }.count))
            day = next
        }
        return out
    }

    struct Options {
        var kind: Kind = .week
        var days: Int? = nil                 // a free period (1004) instead of the kind
        var template: Template = .management
        var hideNames = false
        var saved: (builds: Int, usd: Double?)? = nil
        var filters: [String] = []           // what the report covers, for the header (1046)
        var source = "API"                   // "API", "Mac" or both (1027)
        var asOf: Date? = nil
        var work: ClosedRange<Int>? = 540...1080
    }

    /// 40 rather than 40.0, 33.3 stays.
    static func num(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    /// "45 s", "42 min", "1.5 h", "2.3 days" ("42 Min.", "1,5 Std.", "2,3 Tage").
    static func dur(_ s: Double, locale: Locale = appLocale) -> String {
        func one(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1)).locale(locale)) }
        if s >= 172_800 { return one(s / 86_400) + L(" days", " Tage") }
        if s >= 3570 { return one(s / 3600) + L(" h", " Std.") }
        return s >= 60 ? "\(Int((s / 60).rounded())) " + L("min", "Min.") : "\(Int(s)) s"
    }

    /// The report as Markdown, for a chat, a mail or an issue.
    static func text(_ all: [Deploy], now: Date, zone: TimeZone, options o: Options = Options()) -> String {
        let days = o.days ?? Self.days(o.kind)
        let (cur, prev) = periods(days: days, now: now)
        let n = numbers(all, in: cur, zone: zone, work: o.work), b = numbers(all, in: prev, zone: zone, work: nil)
        let names = o.hideNames ? pseudonyms(all.sorted { $0.at < $1.at }.map(\.project)) : [:]
        func name(_ s: String) -> String { names[s] ?? s }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = zone; f.locale = Locale(identifier: "en_US_POSIX")
        let span = "\(f.string(from: cur.from)) – \(f.string(from: cur.to))"
        let title = o.days != nil ? L("Deploy report, \(days) days", "Deploy-Bericht, \(days) Tage")
            : o.kind == .week ? L("Weekly deploy report", "Wöchentlicher Deploy-Bericht")
            : o.kind == .month ? L("Monthly deploy report", "Monatlicher Deploy-Bericht") : L("Quarterly deploy report", "Quartals-Deploy-Bericht")
        var out = ["## \(title) (\(span), \(zone.identifier))"]
        if !o.filters.isEmpty { out.append(L("Covers: ", "Umfasst: ") + o.filters.joined(separator: ", ")) }
        out.append("")
        func delta(_ a: Int, _ c: Int) -> String { c == 0 && a == 0 ? "" : L(" (before: \(c))", " (davor: \(c))") }
        if n.deploys == 0 && n.failures == 0 && n.rollbacks == 0 {
            out.append(L("No deploys in this time.", "Keine Deploys in diesem Zeitraum."))
        } else {
            let rate = n.failureRate.map { " (\(num($0)) %)" } ?? ""
            out.append("- **Deploys**: \(n.deploys)\(delta(n.deploys, b.deploys)) \(sparkline(perDay(all, in: cur, zone: zone)))")
            out.append("- **Failures**: \(n.failures)\(rate)\(delta(n.failures, b.failures))")
            if o.template != .short {
                let bm = num(n.buildMinutes), before = num(b.buildMinutes)
                out.append("- **Build minutes**: \(bm)" + (b.buildMinutes > 0 ? L(" (before: \(before))", " (davor: \(before))") : ""))
                out.append("- **Rolled back**: \(n.rollbacks)")
            }
        }
        if let s = o.saved, o.template != .short {
            let usd = s.usd.map { String(format: ", ~$%.0f", $0) } ?? ""
            out.append("- **Saved**: " + L("\(s.builds) builds skipped\(usd)", "\(s.builds) Builds gespart\(usd)"))
        }
        if o.template == .technical, !n.slowest.isEmpty {
            out.append("- **Slowest builds**: " + n.slowest.map { "\(name($0.project)) \(dur($0.seconds ?? 0))" }.joined(separator: ", "))
        }
        if o.template != .short, !n.projects.isEmpty {
            out.append("- **Projects**: " + n.projects.prefix(o.template == .technical ? 20 : 5).map { "\(name($0.name)) \($0.deploys)/\($0.failures)" }.joined(separator: ", "))
        }
        if o.template != .short {
            let d = dora(all, in: cur)
            let lt = d.leadTime.map { dur($0) } ?? "–", cfr = d.changeFailureRate.map { "\(num($0)) %" } ?? "–", ttr = d.timeToRestore.map { dur($0) } ?? "–"
            let perDay = String(format: "%.2f", Double(d.deploys) / Double(d.days))
            out.append("- **DORA**: " + L("\(perDay) deploys/day, lead time \(lt), change failure rate \(cfr), time to restore \(ttr) (estimate)",
                                          "\(perDay) Deploys/Tag, Durchlaufzeit \(lt), Änderungs-Fehlerquote \(cfr), Wiederherstellung \(ttr) (Schätzung)"))
        }
        if o.template == .technical {
            if let p50 = n.buildP50, let p90 = n.buildP90 { out.append("- **Build time**: p50 \(dur(p50)), p90 \(dur(p90))") }
            if let x = n.outsideHours { out.append("- **Outside working hours**: \(num(x)) %") }
            out.append("- **Break glass**: \(n.forced)")
            if !n.errorKinds.isEmpty { out.append("- **Error kinds**: " + n.errorKinds.map { "\($0.kind) \($0.count)" }.joined(separator: ", ")) }
        }
        let shipped = wentLive(all, in: cur)
        if o.template == .management, !shipped.isEmpty {
            out.append("- **Went live**: " + shipped.prefix(10).map { "\(name($0.project)): \($0.title)" }.joined(separator: "; "))
        }
        out.append("")
        out.append(footer(source: o.source, asOf: o.asOf, now: now, zone: zone))
        return out.joined(separator: "\n")
    }

    /// Where the numbers come from (1027).
    static func footer(source: String, asOf: Date?, now: Date, zone: TimeZone) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.timeZone = zone; f.locale = Locale(identifier: "en_US_POSIX")
        let when = f.string(from: asOf ?? now)
        return L("Made on iPhone by Deploy Center, data as of \(when), source: \(source).",
                 "Erstellt auf dem iPhone mit Deploy Center, Stand \(when), Quelle: \(source).")
    }

    /// One line per project (1001): project,deploys,failures,buildMinutes. A cell that starts with = + - @ is defused.
    static func csv(_ n: Numbers) -> String {
        func cell(_ s: String) -> String {
            let t = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
            return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return (["project,deploys,failures,buildMinutes"] + n.projects.map { "\(cell($0.name)),\($0.deploys),\($0.failures),\($0.buildMinutes)" })
            .joined(separator: "\n") + "\n"
    }

    // MARK: Profile fulfilment over time (monthly)

    /// What one project met of one profile, the latest reading of a month.
    struct ProfileSnapshot: Codable, Equatable {
        var month: String      // "2026-12"
        var project: String
        var profile: String
        var met: Int
        var total: Int
    }

    static let profileHistoryKey = "profileHistory"
    static let profileMonths = 24

    static func month(_ d: Date, zone: TimeZone) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM"; f.timeZone = zone; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }

    /// <list> with <new> in it: one entry per month, project and profile, the last 24 months of each pair.
    static func record(_ new: ProfileSnapshot, in list: [ProfileSnapshot]) -> [ProfileSnapshot] {
        func same(_ s: ProfileSnapshot) -> Bool { s.project == new.project && s.profile == new.profile }
        let mine = (list.filter { same($0) && $0.month != new.month } + [new]).sorted { $0.month < $1.month }
        return list.filter { !same($0) } + mine.suffix(profileMonths)
    }

    /// The monthly report of one project and profile as Markdown, oldest month first; nil without a reading.
    static func profileReport(_ list: [ProfileSnapshot], project: String, shown: String, profile: String, title: String) -> String? {
        let rows = list.filter { $0.project == project && $0.profile == profile }.sorted { $0.month < $1.month }
        guard !rows.isEmpty else { return nil }
        var out = ["## " + L("Profile “\(title)” over time: \(shown)", "Profil „\(title)“ über Zeit: \(shown)"), ""]
        var before: Int?
        for r in rows {
            let change = before.map { r.met == $0 ? "" : String(format: " (%+d)", r.met - $0) } ?? ""
            out.append("- **\(r.month)**: \(r.met)/\(r.total)\(change)")
            before = r.met
        }
        out.append("")
        out.append(L("One line per month in which this iPhone read the team file (the last reading counts). A recommendation, not a certification.",
                     "Eine Zeile je Monat, in dem dieses iPhone die Teamdatei gelesen hat (der letzte Stand zählt). Eine Empfehlung, keine Zertifizierung."))
        return out.joined(separator: "\n")
    }

    // MARK: For people outside the team (1023, 1024)

    /// What went live in plain words: the titles of live deploys without commit hashes, "feat:"-style prefixes and
    /// pull request numbers, each once per project, newest first.
    static func wentLive(_ all: [Deploy], in p: Period) -> [(project: String, title: String)] {
        var seen = Set<String>(), out: [(String, String)] = []
        for d in all.filter({ $0.live && !$0.forced && $0.at >= p.from && $0.at < p.to }).sorted(by: { $0.at > $1.at }) {
            guard let t = d.title.map(plain), !t.isEmpty, seen.insert(d.project + "|" + t).inserted else { continue }
            out.append((d.project, t))
        }
        return out
    }

    static func plain(_ title: String) -> String {
        var t = title.replacingOccurrences(of: #"\b[0-9a-f]{7,40}\b"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^\s*[a-z]+(\([^)]*\))?!?:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s*\(?#[0-9]+\)?"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// Release notes of the period: per project, the plain titles (1024).
    static func releaseNotes(_ all: [Deploy], in p: Period) -> String {
        let items = wentLive(all, in: p)
        guard !items.isEmpty else { return L("Nothing went live.", "Nichts ging live.") }
        let byProject = Dictionary(grouping: items, by: \.project)
        return byProject.keys.sorted().map { k in "### \(k)\n" + byProject[k]!.map { "- \($0.title)" }.joined(separator: "\n") }.joined(separator: "\n\n")
    }
}
