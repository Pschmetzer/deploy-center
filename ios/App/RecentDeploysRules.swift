// Deploy Center for iPhone — Rules of the "Recent deploys" sheet: filters, search, the day titles, the line of a deploy,
// what VoiceOver says and the text to share (IDEEN-74 B 863-910). Read only. No UIKit: ios/test.sh compiles it.

import Foundation

enum RecentDeploys {
    enum Filter: String, CaseIterable { case all, failed, live }
    static let periods = [7, 14, 30]
    /// How many projects are read afresh, and how many at once.
    static let freshCount = 8, parallel = 4

    static func filterTitle(_ f: Filter) -> String {
        switch f { case .all: L("All", "Alle"); case .failed: L("Failed", "Fehlgeschlagen"); case .live: L("Went live", "Live gegangen") }
    }
    static func periodTitle(_ days: Int) -> String { L("Last \(days) days", "Letzte \(days) Tage") }

    static func wentLive(_ r: DeployRecord) -> Bool { ["ready", "live", "deactivated"].contains(r.state.lowercased()) }

    /// The sources with only the deploys the filter and the search keep (project name or commit title, any case).
    static func narrow(_ sources: [DeployTimeline.Source], filter: Filter, search: String) -> [DeployTimeline.Source] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return sources.map { s in
            let nameHit = q.isEmpty || s.name.localizedCaseInsensitiveContains(q)
            let records = s.records.filter { r in
                (filter == .all || (filter == .failed ? r.failed : wentLive(r)))
                    && (nameHit || (r.title?.localizedCaseInsensitiveContains(q) ?? false))
            }
            return DeployTimeline.Source(key: s.key, name: s.name, records: records, provider: s.provider)
        }
    }

    /// The overview is shown only when there is something in it.
    /// The builds running now, for "who is working on what". `shown` is how a person's name appears (initials when authors are hidden).
    static func running(_ read: [(project: String, records: [DeployRecord])], shown: (String) -> String) -> [TeamDaily.Running] {
        read.flatMap { s in
            s.records.filter { PhoneProject.buildingStates.contains($0.state.lowercased()) }
                .map { TeamDaily.Running(project: s.project, env: "Production", starter: $0.creator.map(shown), since: $0.at) }
        }
    }
    static func glanceWorthShowing(live: Int, failed: Int, waiting: Int) -> Bool { live + failed + waiting > 0 }

    /// "Today · 6 deploys · 2 failed", "Wed, 16 Dec · 1 deploy".
    static func dayTitle(_ d: DeployTimeline.Day, calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        let name: String
        switch d.label {
        case .today: name = L("Today", "Heute")
        case .yesterday: name = L("Yesterday", "Gestern")
        case .date(let date): name = date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated))
        }
        var out = name + " · " + plural(d.items.count, ("deploy", "Deploy"), ("deploys", "Deploys"))
        if d.failures > 0 { out += " · " + L("\(d.failures) failed", "\(d.failures) fehlgeschlagen") }
        return out
    }

    /// The build's time, "2 min"; nil without both times or for a build that ran on (no end yet).
    static func duration(_ r: DeployRecord) -> String? {
        guard let a = r.at, let b = r.finishedAt, b > a else { return nil }
        return DeployStats.duration(b.timeIntervalSince(a))
    }

    static func shortSha(_ r: DeployRecord) -> String? { r.sha.map { String($0.prefix(7)) } }

    /// "shop-web went live at 14:05: Fix login", "shop-web failed at 14:05".
    static func spoken(name: String, _ r: DeployRecord, at: Date, calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        let time = at.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute())
        let what: String
        if r.failed { what = L("\(name) failed at \(time)", "\(name) ist um \(time) fehlgeschlagen") }
        else if wentLive(r) { what = L("\(name) went live at \(time)", "\(name) ging um \(time) live") }
        else { what = L("\(name) at \(time): ", "\(name) um \(time): ") + PhoneProject.stateWord(r.state) }
        return what + (r.title.map { ": " + $0 } ?? "") + (r.current ? L(", live now", ", jetzt live") : "")
    }

    /// "Could not read shop-web, api: the list may be incomplete." The names are the shown ones (stand-ins with "Hide names").
    static func unreadText(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " +\(names.count - 3)" : "")
        return L("Could not read \(shown): the list may be incomplete.", "Nicht gelesen: \(shown). Die Liste kann unvollständig sein.")
    }

    /// At most five names and how many more.
    static func chips(_ names: [String], limit: Int = 5) -> (names: [String], more: Int) {
        (Array(names.prefix(limit)), max(names.count - limit, 0))
    }

    /// A stand-up text: day, project, state and time; no commit text.
    static func shareText(_ days: [DeployTimeline.Day], calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        var lines: [String] = []
        for d in days {
            lines.append(dayTitle(d, calendar: calendar, locale: locale))
            for i in d.items {
                let time = i.at.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute())
                lines.append("- " + i.projectName + " · " + PhoneProject.stateWord(i.record.state) + " · " + time)
            }
        }
        return lines.joined(separator: "\n")
    }
}
