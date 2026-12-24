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

/// The health card's grade over time: one value per day is kept (14 days), and the change is against a week ago.
enum HealthTrend {
    static let defaultsKey = "healthTrend"
    struct Point: Codable, Equatable { let day: Date; let score: Int }

    /// The kept points with today's score set (one per day, the last 14 days).
    static func record(_ score: Int, now: Date = Date(), into points: [Point], calendar: Calendar = .current) -> [Point] {
        let day = calendar.startOfDay(for: now)
        var out = points.filter { !calendar.isDate($0.day, inSameDayAs: day) && now.timeIntervalSince($0.day) < 14 * 86_400 }
        out.append(Point(day: day, score: score))
        return out.sorted { $0.day < $1.day }
    }
    /// Today's score against the newest one at least 7 days old; nil without one.
    static func delta(_ score: Int, points: [Point], now: Date = Date(), calendar: Calendar = .current) -> Int? {
        let weekAgo = calendar.startOfDay(for: now).addingTimeInterval(-7 * 86_400)
        guard let old = points.filter({ $0.day <= weekAgo }).max(by: { $0.day < $1.day }) else { return nil }
        return score - old.score
    }
    /// "↑ 4 since last week", "↓ 2 since last week"; nothing for no change.
    static func text(_ delta: Int?) -> String? {
        guard let d = delta, d != 0 else { return nil }
        return (d > 0 ? "↑ \(d)" : "↓ \(-d)") + L(" since last week", " seit letzter Woche")
    }
    static func load(_ d: UserDefaults = .standard) -> [Point] {
        d.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode([Point].self, from: $0) } ?? []
    }
    static func save(_ points: [Point], _ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(points) { d.set(data, forKey: defaultsKey) }
    }
}

/// What the health card shows of the outages: the first few, how many more, and which are new since the last look.
enum HealthCardRules {
    static let shown = 3
    static let seenKey = "healthSeenOutages"
    /// The outages to show and how many are left out ("+17 more").
    static func visible<T>(_ all: [T], limit: Int = shown) -> (items: [T], more: Int) {
        (Array(all.prefix(limit)), max(all.count - limit, 0))
    }
    /// Keys not in the set seen last time; nothing is new on the very first look.
    static func fresh(_ keys: [String], seen: [String]?) -> Set<String> {
        guard let seen else { return [] }
        return Set(keys).subtracting(seen)
    }
    /// Everything healthy: grade A and no outage. The card is then one line.
    static func allGood(score: Int?, outages: Int) -> Bool { outages == 0 && (score ?? 0) >= 90 }
    /// "3 projects without history yet"; nil when every project has one.
    static func unreadText(_ n: Int) -> String? {
        n > 0 ? plural(n, ("project without history yet", "Projekt noch ohne Verlauf"), ("projects without history yet", "Projekte noch ohne Verlauf")) : nil
    }
    /// The word for a score: good, fair, poor.
    static func word(_ score: Int) -> String { score >= 80 ? L("good", "gut") : score >= 50 ? L("fair", "mittel") : L("poor", "schlecht") }
    /// The heart next to the word, on the same steps.
    static func icon(_ score: Int) -> String { score >= 80 ? "heart.fill" : score >= 50 ? "heart" : "heart.slash" }
}

extension KeyHealth {
    /// "4,500 of 5,000 left · resets 14:05", the numbers grouped for the app's language.
    static func limitLine(_ l: Limit, now: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        let n = { (x: Int) in x.formatted(.number.locale(locale)) }
        let base = L("\(n(l.remaining)) of \(n(l.limit)) left", "\(n(l.remaining)) von \(n(l.limit)) übrig")
        guard let r = l.resetAt, r > now else { return base }
        return base + L(" · resets ", " · neu ab ") + StatusCardText.stamp(r, now: now, calendar: calendar, locale: locale)
    }
    /// The share left, 0...1, for the bar.
    static func fraction(_ l: Limit) -> Double { l.limit > 0 ? min(max(Double(l.remaining) / Double(l.limit), 0), 1) : 0 }
    /// "seen 3 min ago", "seen just now".
    static func seenText(_ l: Limit, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(l.seen)
        if s < 60 { return L("seen just now", "gerade gesehen") }
        if s < 3600 { let m = Int(s / 60); return L("seen \(m) min ago", "vor \(m) Min. gesehen") }
        if s < 48 * 3600 { let h = Int(s / 3600); return L("seen \(h) h ago", "vor \(h) Std. gesehen") }
        return L("seen \(Int(s / 86_400)) days ago", "vor \(Int(s / 86_400)) Tagen gesehen")
    }
    /// The hosts worth a row: only those with a key (GitHub, Vercel, Render).
    static func hosts(github: Bool, vercel: Bool, render: Bool) -> [(name: String, host: String)] {
        [("GitHub", "api.github.com", github), ("Vercel", "api.vercel.com", vercel), ("Render", "api.render.com", render)]
            .filter { $0.2 }.map { ($0.0, $0.1) }
    }
    /// "ends in 40 days (30 Jan)": the words and the date, so it can go into a calendar.
    static func expiryLine(_ end: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        let e = expiry(of: end, now: now)
        guard e != .over else { return expiryText(e) }
        let date = end.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated))
        return expiryText(e) + " (" + date + ")"
    }
    /// When to remind: a week before the end, or nil when that is past.
    static func reminderDate(_ end: Date, now: Date = Date()) -> Date? {
        let at = end.addingTimeInterval(-7 * 86_400)
        return at > now ? at : nil
    }
}
