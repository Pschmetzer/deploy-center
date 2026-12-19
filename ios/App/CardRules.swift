// Pure rules behind the status picture and the autopilot card (IDEEN-74 B, items 1010-1051). No UIKit: ios/test.sh compiles it.

import Foundation

/// What the shared status picture says. Times are absolute: the picture is read later, elsewhere.
enum StatusCardText {
    /// "Live since 16 Dec, 14:05"; the year only when it is not this year's.
    static func liveSince(_ at: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        L("Live since ", "Live seit ") + stamp(at, now: now, calendar: calendar, locale: locale)
    }
    /// "As of 14:05" today, "As of 16 Dec, 14:05" on another day.
    static func asOf(_ now: Date, today: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        L("As of ", "Stand ") + stamp(now, now: today, calendar: calendar, locale: locale)
    }
    static func stamp(_ d: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        var f = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute()
        if calendar.isDate(d, inSameDayAs: now) { return d.formatted(f) }
        f = f.day().month(.abbreviated)
        if calendar.component(.year, from: d) != calendar.component(.year, from: now) { f = f.year() }
        return d.formatted(f)
    }
    /// The line under the state: "2 commits waiting", "Up to date" for 0, nothing when unknown or while it builds or failed.
    static func pendingLine(_ n: Int?, building: Bool, failed: Bool) -> String? {
        guard let n, !building, !failed else { return nil }
        return n > 0 ? plural(n, ("commit waiting", "Commit wartet"), ("commits waiting", "Commits warten")) : L("Up to date", "Aktuell")
    }
    /// The likely cause of a failure as one sentence: never with "Hide names", never a log line (it stops at the first line break).
    static func cause(_ memo: String?, failed: Bool, hideNames: Bool) -> String? {
        guard failed, !hideNames, let m = memo?.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces), !m.isEmpty else { return nil }
        return m.count > 140 ? String(m.prefix(139)) + "…" : m
    }
    /// What VoiceOver says on the share button: "Share a picture of the status: shop-web, live".
    static func shareLabel(name: String, state: String) -> String {
        L("Share a picture of the status: \(name), \(state)", "Bild des Status teilen: \(name), \(state)")
    }
}

/// How old the Mac's autopilot state is: fresh, old (over an hour, shown with a warning) or stale (over a day, only "not seen").
enum AutopilotAge: Equatable {
    case fresh, old, stale
    static let oldAfter: TimeInterval = 3600
    static let staleAfter: TimeInterval = 24 * 3600
    static func level(at: Date, now: Date = Date()) -> AutopilotAge {
        let age = now.timeIntervalSince(at)
        return age >= staleAfter ? .stale : age >= oldAfter ? .old : .fresh
    }
    /// "Mac not seen for 2 days" / "Studio not seen for 2 days".
    static func unseen(at: Date, mac: String?, now: Date = Date()) -> String {
        let days = max(Int(now.timeIntervalSince(at) / 86_400), 1)
        let span = plural(days, ("day", "Tag"), ("days", "Tagen"))
        if let m = mac, !m.isEmpty { return L("\(m) not seen for \(span)", "\(m) seit \(span) nicht gesehen") }
        return L("Mac not seen for \(span)", "Mac seit \(span) nicht gesehen")
    }
    /// "From your Mac" or "From Studio", the name the Mac sent with its state.
    static func source(_ mac: String?) -> String {
        if let m = mac?.trimmingCharacters(in: .whitespaces), !m.isEmpty { return L("From \(m), ", "Von \(m), ") }
        return L("From your Mac, ", "Von deinem Mac, ")
    }
}

/// The numbers and warnings of the autopilot card.
enum AutopilotFacts {
    struct Tile: Equatable { let count: Int; let word: String; let kind: Kind }
    enum Kind: Equatable { case openPRs, merged, live }
    enum Warning: Equatable {
        case conflicts(Int), disk(days: Int, urgent: Bool), claude(until: Date?)
        /// A disk that is full within a day is red, the rest orange.
        var urgent: Bool { if case .disk(_, let u) = self { return u }; return false }
    }

    /// Projects that went live today.
    static func liveToday(_ projects: [PhoneProject], now: Date = Date(), calendar: Calendar = .current) -> Int {
        projects.filter { $0.liveAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }.count
    }
    /// Open pull requests always (when known), merged and live today only when more than 0.
    static func tiles(_ a: DeploySnapshot.Autopilot, live: Int, now: Date = Date(), calendar: Calendar = .current) -> [Tile] {
        var out: [Tile] = []
        if let n = a.openPRs { out.append(Tile(count: n, word: n == 1 ? L("open PR", "offener PR") : L("open PRs", "offene PRs"), kind: .openPRs)) }
        if let m = a.mergedToday(at: now, calendar: calendar), m > 0 { out.append(Tile(count: m, word: L("merged today", "heute gemergt"), kind: .merged)) }
        if live > 0 { out.append(Tile(count: live, word: L("live today", "heute live"), kind: .live)) }
        return out
    }
    /// The numbers as one sentence for VoiceOver: "3 open PRs, 2 merged today".
    static func spoken(_ tiles: [Tile]) -> String {
        tiles.map { "\($0.count) \($0.word)" }.joined(separator: ", ")
    }
    /// Problems first: conflicts, the disk (urgent at a day or less), the Claude limit.
    static func warnings(_ a: DeploySnapshot.Autopilot) -> [Warning] {
        var out: [Warning] = []
        if let c = a.conflicts, c > 0 { out.append(.conflicts(c)) }
        if let d = a.diskFullInDays { out.append(.disk(days: d, urgent: d <= 1)) }
        if a.claudeLimited == true { out.append(.claude(until: a.claudeResetsAt)) }
        return out
    }
    static func text(_ w: Warning, now: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        switch w {
        case .conflicts(let c): return L("Merge conflicts: \(c)", "Merge-Konflikte: \(c)")
        case .disk(let d, _):
            let span = plural(d, ("day", "Tag"), ("days", "Tagen"))
            return L("Mac storage full in \(span)", "Mac-Speicher voll in \(span)")
        case .claude(let until):
            guard let u = until else { return L("Claude limit reached", "Claude-Limit erreicht") }
            return L("Claude limit reached until ", "Claude-Limit erreicht bis ") + StatusCardText.stamp(u, now: now, calendar: calendar, locale: locale)
        }
    }
    static func symbol(_ w: Warning) -> String {
        switch w { case .conflicts: "arrow.triangle.merge"; case .disk: "internaldrive"; case .claude: "hourglass" }
    }
    /// The words the Mac uses for speed mode.
    static let speedExplained = L("Parallel PR rounds, then deploy", "Parallele PR-Runden, dann deployen")
}
