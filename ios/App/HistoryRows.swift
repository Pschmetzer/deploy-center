// Deploy Center for iPhone — Words and numbers of a project's deploy history (IDEEN-74 B): why "make live again"
// is off, the rollback question, search suggestions, the shared state text. Pure logic (no UIKit): it words what
// was read and starts nothing.

import Foundation

enum HistoryRows {
    /// "Broken since when?": the deploys that went live in the `hours` up to `when`, newest first.
    static func wentLive(_ records: [DeployRecord], before when: Date, hours: Double = 48) -> [DeployRecord] {
        let from = when.addingTimeInterval(-hours * 3600)
        return records.filter(\.wasLive)
            .compactMap { r in (r.finishedAt ?? r.at).map { (at: $0, record: r) } }
            .filter { $0.at >= from && $0.at <= when }
            .sorted { $0.at > $1.at }.map(\.record)
    }

    /// Why "Make live again" is not offered; nil when it is. The same rule as "Roll back" in the detail.
    static func goBackBlock(offline: Bool, paused: Bool, building: Bool, working: Bool, neverDeployed: Bool) -> String? {
        if offline { return L("Offline: going back is off.", "Offline: Zurückgehen ist aus.") }
        if working { return L("A deploy or rollback is already running.", "Ein Deploy oder Zurückrollen läuft schon.") }
        if building { return L("Wait until the build ends.", "Warten, bis der Build fertig ist.") }
        if paused { return L("The project is paused.", "Das Projekt ist pausiert.") }
        if neverDeployed { return L("No earlier deploy known.", "Kein früherer Deploy bekannt.") }
        return nil
    }

    /// A title of at most `limit` characters, "…" at the cut.
    static func shortTitle(_ t: String, limit: Int = 80) -> String {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard s.count > limit else { return s }
        return String(s.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// "Make a1b2c3d live again?": the question names what goes live.
    static func rollbackTitle(_ r: DeployRecord) -> String {
        if let s = r.sha, !s.isEmpty { return L("Make \(String(s.prefix(7))) live again?", "\(String(s.prefix(7))) wieder live schalten?") }
        return L("Make this deploy live again?", "Diesen Deploy wieder live schalten?")
    }

    static func rollbackButton(project: String) -> String { L("Make live on \(project)", "Auf \(project) live schalten") }

    /// Whole days since the deploy started.
    static func ageDays(_ r: DeployRecord, now: Date = Date()) -> Int? {
        r.at.map { Int(now.timeIntervalSince($0) / 86_400) }
    }

    /// The dialog's message: what goes live (title shortened), how it is confirmed, how many newer deploys stop
    /// being live, and for an old target its age in days.
    static func rollbackText(records: [DeployRecord]?, target: DeployRecord, unlock: String, now: Date = Date()) -> String {
        let title = target.title.map { shortTitle($0) } ?? ""
        var out = (title.isEmpty ? L("This deploy", "Dieser Deploy") : L("\"\(title)\"", "„\(title)“"))
            + L(" goes live again.", " geht wieder live.")
        if let n = records.flatMap({ HistoryInsight.rollbackSpan($0, target: target.id) }), n > 0 {
            out += " " + plural(n, ("newer deploy is then no longer live.", "neuerer Deploy ist dann nicht mehr live."),
                                ("newer deploys are then no longer live.", "neuere Deploys sind dann nicht mehr live."))
        }
        if HistoryInsight.oldTarget(target, now: now), let d = ageDays(target, now: now) {
            out += L(" It is \(d) days old: check the database and the APIs it uses.", " Er ist \(d) Tage alt: Datenbank und genutzte Schnittstellen prüfen.")
        }
        return out + L(" Asks for \(unlock).", " Fragt nach \(unlock).")
    }

    /// What the search field offers before anything is typed: states and the newest commits.
    static func suggestions(_ records: [DeployRecord], query: String) -> [String] {
        var out = [L("failed", "fehlgeschlagen"), L("live", "live")]
        var seen = Set(out)
        for r in records { if let s = r.sha, !s.isEmpty { let k = String(s.prefix(7)); if seen.insert(k).inserted { out.append(k) } } }
        let q = query.lowercased()
        return Array(out.filter { q.isEmpty || ($0.lowercased().hasPrefix(q) && $0.lowercased() != q) }.prefix(6))
    }

    /// "12 of 15 shown"; nil when all are.
    static func shownCount(shown: Int, total: Int) -> String? {
        shown == total ? nil : L("\(shown) of \(total) shown", "\(shown) von \(total) gezeigt")
    }

    /// An SF Symbol per state, so the state reads without colour.
    /// The filter or the period leaves no row.
    static func nothingShown(_ f: HistoryFilter) -> String {
        switch f {
        case .all: return L("No deploys in this period", "Keine Deploys in diesem Zeitraum")
        case .failed: return L("No failed deploys", "Keine fehlgeschlagenen Deploys")
        case .live: return L("No deploy went live", "Kein Deploy ging live")
        case .canceled: return L("No canceled deploys", "Keine abgebrochenen Deploys")
        }
    }

    /// "Today · 4 deploys, 1 failed"; the year only when it is not this one.
    static func dayTitle(_ d: HistoryInsight.Day, now: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        var name = HistoryInsight.undatedTitle
        if let day = d.day {
            if calendar.isDate(day, inSameDayAs: now) { name = L("Today", "Heute") }
            else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: y) { name = L("Yesterday", "Gestern") }
            else {
                let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated)
                name = day.formatted(calendar.isDate(day, equalTo: now, toGranularity: .year) ? style : style.year())
            }
        }
        var out = name + " · " + plural(d.items.count, ("deploy", "Deploy"), ("deploys", "Deploys"))
        if d.failed > 0 { out += ", " + L("\(d.failed) failed", "\(d.failed) fehlgeschlagen") }
        return out
    }

    static func stateIcon(_ r: DeployRecord) -> String {
        let s = r.state.lowercased()
        if r.failed { return "xmark.circle" }
        if ["canceled", "cancelled"].contains(s) { return "stop.circle" }
        if ["ready", "live", "deactivated"].contains(s) { return "checkmark.circle" }
        return "clock"
    }

    /// A deploy that has started and not ended.
    static func running(_ r: DeployRecord) -> Bool {
        r.finishedAt == nil && !r.failed && PhoneProject.buildingStates.contains(r.state.lowercased())
    }

    /// "running for 3 min" / "läuft seit 3 min".
    static func runningFor(since: Date, now: Date = Date()) -> String {
        let m = max(Int(now.timeIntervalSince(since) / 60), 0)
        return m < 1 ? L("running for less than a minute", "läuft seit weniger als einer Minute") : L("running for \(m) min", "läuft seit \(m) min")
    }

    /// Deploys per week with one decimal in the app's language ("2,5" in German).
    static func perWeek(_ w: Double, locale: Locale) -> String {
        w.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    /// A share as a percentage in the app's language ("12%" / "12 %").
    static func percent(_ f: Double, locale: Locale) -> String {
        f.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// From 20 % failed builds on the rate is worth a colour.
    static func highFailureRate(_ f: Double) -> Bool { f >= 0.2 }

    /// "shop-web: a1b2c3d is live", said after a rollback moved "live now".
    static func liveAnnouncement(project: String, record: DeployRecord) -> String {
        let what = record.sha.map { String($0.prefix(7)) } ?? record.title.map { shortTitle($0, limit: 40) } ?? L("an earlier deploy", "ein früherer Deploy")
        return L("\(project): \(what) is live", "\(project): \(what) ist live")
    }

    /// The state as text for a chat or a ticket: no null sentence, at most `limit` project lines.
    static func shareText(entries: [String], waitingPRs: Int, waitingProjects: Int, demo: Bool, limit: Int = 20) -> String {
        var lines: [String]
        if waitingPRs == 0 {
            lines = [L("Deploy Center: nothing waits", "Deploy Center: nichts wartet")]
        } else {
            lines = [L("Deploy Center: \(plural(waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) waiting in \(plural(waitingProjects, ("project", "Projekt"), ("projects", "Projekten")))",
                       "Deploy Center: \(plural(waitingPRs, ("PR", "PR"), ("PRs", "PRs"))) \(waitingPRs == 1 ? "wartet" : "warten") in \(plural(waitingProjects, ("project", "Projekt"), ("projects", "Projekten")))")]
        }
        lines += entries.prefix(limit).map { "• " + $0 }
        if entries.count > limit { lines.append(L("… and \(entries.count - limit) more", "… und \(entries.count - limit) weitere")) }
        if demo { lines.append(L("(demo data)", "(Demodaten)")) }
        return lines.joined(separator: "\n")
    }
}
