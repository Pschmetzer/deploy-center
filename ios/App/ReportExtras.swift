// Deploy Center for iPhone — the rest of the reports (IDEEN-74 N): the hygiene report with a score (the same score as
// `deploys project-hygiene`: the share of projects without a finding), the note that the weekly report is ready (Friday
// 16:00 in the team's time), waiting times, the error budget of an SLO, the year in review (no ranking of people) and
// the spoken sentence for Siri. Pure logic; Foundation only.

import Foundation

enum ReportExtras {
    // MARK: Hygiene (1030–1036, 1038)

    struct ProjectFacts: Equatable {
        var name: String
        var lastLive: Date?
        var owner: String?
        var approvals: Int?          // production approvals the team file asks for; nil: not known
        var branchProtected: Bool?   // nil: not known (no rights to read it)
        var oldPublicPreviews = 0    // previews older than 30 days reachable without a login
    }

    enum Finding: String, CaseIterable { case stale, noOwner = "no-owner", unguarded, unprotected, oldPreviews = "old-previews" }

    struct Hygiene: Equatable {
        var findings: [String: [Finding]]   // project → what to tidy
        var keysExpiring: [String]          // accounts whose key runs out within 14 days (not about one project)
        var score: Int                      // percent of projects without a finding; 100 without projects
        var tidy: Int
        var total: Int
    }

    /// <keys>: account → the key's end date. What is not known (nil) is no finding.
    static func hygiene(_ projects: [ProjectFacts], keys: [String: Date] = [:], now: Date, staleDays: Int = 90) -> Hygiene {
        var f: [String: [Finding]] = [:]
        for p in projects {
            var x: [Finding] = []
            if p.lastLive.map({ now.timeIntervalSince($0) > Double(staleDays) * 86_400 }) ?? true { x.append(.stale) }
            if (p.owner ?? "").isEmpty { x.append(.noOwner) }
            if p.approvals == 0 { x.append(.unguarded) }
            if p.branchProtected == false { x.append(.unprotected) }
            if p.oldPublicPreviews > 0 { x.append(.oldPreviews) }
            if !x.isEmpty { f[p.name] = x }
        }
        let expiring = keys.filter { $0.value.timeIntervalSince(now) <= 14 * 86_400 }.keys.sorted()
        let n = Set(projects.map(\.name)).count, tidy = n - f.count
        return Hygiene(findings: f, keysExpiring: expiring, score: n == 0 ? 100 : tidy * 100 / n, tidy: tidy, total: n)
    }

    static func says(_ x: Finding) -> String {
        switch x {
        case .stale: return L("no deploy for 90 days", "seit 90 Tagen kein Deploy")
        case .noOwner: return L("no owner", "kein Besitzer")
        case .unguarded: return L("production without approval", "Produktion ohne Freigabe")
        case .unprotected: return L("branch not protected", "Branch nicht geschützt")
        case .oldPreviews: return L("public previews older than 30 days", "öffentliche Previews älter als 30 Tage")
        }
    }

    static func text(_ h: Hygiene, names: [String: String] = [:]) -> String {
        let s = h.score, t = h.tidy, n = h.total
        var out = [L("Hygiene: \(t) of \(n) project(s) tidy (score \(s))", "Hygiene: \(t) von \(n) Projekt(en) in Ordnung (Punktzahl \(s))")]
        for p in h.findings.keys.sorted() { out.append("- \(names[p] ?? p): " + h.findings[p]!.map(says).joined(separator: ", ")) }
        if !h.keysExpiring.isEmpty { out.append(L("Keys running out soon: ", "Schlüssel laufen bald ab: ") + h.keysExpiring.joined(separator: ", ")) }
        return out.joined(separator: "\n")
    }

    // MARK: Routine (1003, 1006, 1008)

    /// The next Friday 16:00 in the team's zone after <now>: when the weekly report is ready.
    static func nextReady(after now: Date, zone: TimeZone) -> Date? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        return cal.nextDate(after: now, matching: DateComponents(hour: 16, minute: 0, second: 0, weekday: 6), matchingPolicy: .nextTime)
    }

    static let readyNote = L("The weekly report is ready", "Der Wochenbericht ist fertig")

    /// The time all waiting projects have waited, summed (1006): <since> are the oldest waiting changes.
    static func waiting(_ since: [Date?], now: Date) -> TimeInterval {
        since.compactMap { $0 }.map { max(0, now.timeIntervalSince($0)) }.reduce(0, +)
    }

    /// The median time from asking for an approval to getting it (1008); nil without any.
    static func approvalWait(_ waits: [TimeInterval]) -> TimeInterval? { WeeklyReport.median(waits.filter { $0 >= 0 }) }

    // MARK: Error budget (1022)

    struct ErrorBudget: Equatable { var allowedMinutes: Double; var usedMinutes: Double; var usedPercent: Int; var over: Bool }

    /// An SLO of <slo> % over <days>: the minutes that may be down, and how much of it <downMinutes> used.
    static func errorBudget(slo: Double, days: Int, downMinutes: Double) -> ErrorBudget? {
        guard slo > 0, slo < 100, days > 0, downMinutes >= 0, downMinutes.isFinite else { return nil }
        let allowed = (Double(days) * 1440 * (100 - slo) / 100 * 10).rounded() / 10
        let pct = allowed > 0 ? Int((downMinutes / allowed * 100).rounded()) : 0
        return ErrorBudget(allowedMinutes: allowed, usedMinutes: downMinutes, usedPercent: pct, over: downMinutes > allowed)
    }

    static func says(_ b: ErrorBudget, slo: Double) -> String {
        let s = String(format: "%g", slo), p = b.usedPercent, a = String(format: "%g", b.allowedMinutes)
        return b.over ? L("SLO \(s) %: error budget used up (\(p) % of \(a) min)", "SLO \(s) %: Fehlerbudget aufgebraucht (\(p) % von \(a) Min.)")
                      : L("SLO \(s) %: \(p) % of the error budget used (\(a) min)", "SLO \(s) %: \(p) % des Fehlerbudgets verbraucht (\(a) Min.)")
    }

    // MARK: The year (1029)

    struct Year: Equatable {
        var year: Int
        var deploys: Int
        var failures: Int
        var busiestMonth: Int?       // 1...12
        var busiestWeekday: Int?     // 1 Sunday ... 7 Saturday
        var projects: Int
        var fastestRestore: TimeInterval?
    }

    /// The year in review: counts for the team only, never a ranking of people.
    static func year(_ all: [WeeklyReport.Deploy], year: Int, zone: TimeZone) -> Year {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let ds = all.filter { cal.component(.year, from: $0.at) == year }
        let live = ds.filter(\.live)
        func most(_ c: Calendar.Component) -> Int? {
            Dictionary(grouping: live, by: { cal.component(c, from: $0.at) }).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
        }
        let sorted = all.sorted { $0.at < $1.at }
        let restores = ds.filter(\.failed).compactMap { f in sorted.first { $0.project == f.project && $0.at > f.at && $0.live }.map { $0.at.timeIntervalSince(f.at) } }
        return Year(year: year, deploys: live.count, failures: ds.filter(\.failed).count, busiestMonth: most(.month), busiestWeekday: most(.weekday),
                    projects: Set(live.map(\.project)).count, fastestRestore: restores.min())
    }

    // MARK: Spoken (1049)

    /// "This week: 12 deploys, 1 failed, 3 fewer than the week before." For Siri; no names.
    static func spoken(_ n: WeeklyReport.Numbers, before b: WeeklyReport.Numbers) -> String {
        let d = n.deploys, f = n.failures
        if d == 0 && f == 0 { return L("No deploys this week.", "Diese Woche keine Deploys.") }
        let first = d == 1 ? L("This week: 1 deploy", "Diese Woche: 1 Deploy") : L("This week: \(d) deploys", "Diese Woche: \(d) Deploys")
        let fail = f == 0 ? L(", none failed", ", keiner fehlgeschlagen") : f == 1 ? L(", 1 failed", ", 1 fehlgeschlagen") : L(", \(f) failed", ", \(f) fehlgeschlagen")
        let diff = d - b.deploys, x = abs(diff)
        let cmp = b.deploys == 0 || diff == 0 ? "" : diff > 0 ? L(", \(x) more than the week before", ", \(x) mehr als in der Woche davor")
                                                             : L(", \(x) fewer than the week before", ", \(x) weniger als in der Woche davor")
        return first + fail + cmp + "."
    }
}
