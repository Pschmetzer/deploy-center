// Deploy Center for iPhone — Sorting, "since your last visit", notes, warnings before a deploy and the saved
// failure log. No UI here: ios/Tests compiles this file.

import Foundation

/// The order inside each section of the list. The sections themselves stay.
enum ListSort: String, CaseIterable {
    case standard, name, recent, waiting, oldest, deployed, urgent
    static let defaultsKey = "listSort"
    var title: String {
        switch self {
        case .standard: L("As loaded", "Wie geladen")
        case .name: L("By name", "Nach Name")
        case .recent: L("Last active", "Zuletzt aktiv")
        case .waiting: L("Most waiting commits", "Meiste wartende Commits")
        case .oldest: L("Oldest change first", "Älteste Änderung zuerst")
        case .deployed: L("Last deployed", "Zuletzt deployt")
        case .urgent: L("Needs attention first", "Dringendes zuerst")
        }
    }
    /// `frozen`: the keys of waiting projects a freeze holds; only "Needs attention first" looks at them.
    func sorted(_ all: [PhoneProject], frozen: Set<String> = []) -> [PhoneProject] {
        switch self {
        case .standard: return all
        case .name: return all.sorted(by: PhoneProject.nameOrder)
        case .recent:
            func active(_ p: PhoneProject) -> Date { [p.liveAt, p.latestAt, p.headAt].compactMap { $0 }.max() ?? .distantPast }
            return all.sorted { active($0) != active($1) ? active($0) > active($1) : PhoneProject.nameOrder($0, $1) }
        case .oldest:
            // Projects with a waiting change first, the one that waits longest on top; the rest by name.
            return all.sorted { a, b in
                switch (a.oldestPendingAt, b.oldestPendingAt) {
                case let (x?, y?): return x != y ? x < y : PhoneProject.nameOrder(a, b)
                case (_?, nil): return true
                case (nil, _?): return false
                default: return PhoneProject.nameOrder(a, b)
                }
            }
        case .urgent:
            // For the repository view, which has no state sections: failed, then held by a freeze, then building, then the
            // longest wait; the rest by name.
            func rank(_ p: PhoneProject) -> Int { ListSort.attentionRank(p, frozen: frozen) }
            return all.sorted { a, b in
                if rank(a) != rank(b) { return rank(a) < rank(b) }
                if let x = a.oldestPendingAt, let y = b.oldestPendingAt, x != y { return x < y }
                return PhoneProject.nameOrder(a, b)
            }
        case .deployed:
            return all.sorted { a, b in
                let x = a.liveAt ?? .distantPast, y = b.liveAt ?? .distantPast
                return x != y ? x > y : PhoneProject.nameOrder(a, b)
            }
        case .waiting:
            // An unknown count goes after the known ones but before nothing at all: it may well be many.
            func count(_ n: Int?) -> Double { n.map(Double.init) ?? 0.5 }
            return all.sorted { a, b in
                let x = (count(a.pendingCommits), count(a.pendingPRs)), y = (count(b.pendingCommits), count(b.pendingPRs))
                return x != y ? x > y : PhoneProject.nameOrder(a, b)
            }
        }
    }
}

extension ListSort {
    /// "Needs attention first" as one rule: a failure (0), then a waiting change a freeze holds (1), a running build (2),
    /// waiting (3), everything else (4).
    static func attentionRank(_ p: PhoneProject, frozen: Set<String>) -> Int {
        if p.failed { return 0 }
        if p.building { return 2 }
        if frozen.contains(p.key) && p.waits { return 1 }
        return p.oldestPendingAt != nil ? 3 : 4
    }
}

/// What happened since the list was last seen.
enum SinceVisit {
    static let defaultsKey = "lastSeenAt"
    static func count(_ projects: [PhoneProject], since: Date) -> (live: Int, failed: Int) {
        (projects.filter { !$0.failed && ($0.liveAt ?? .distantPast) > since }.count,
         projects.filter { $0.failed && ($0.latestAt ?? .distantPast) > since }.count)
    }
    /// Whether the row has news since `since`: a new failure, a new waiting commit or gone live. A running build is none yet.
    static func isNew(_ p: PhoneProject, since: Date) -> Bool {
        if p.building { return false }
        if p.failed { return (p.latestAt ?? .distantPast) > since }
        if p.waits { return p.changed && (p.headAt ?? .distantPast) > since }
        return (p.liveAt ?? .distantPast) > since
    }
    /// A section with the rows that are new since `since` first, each part in its own order, and the key of the first row
    /// seen before, where the divider goes. No divider (nil) and no new order when the rows are all new or all seen.
    static func divided(_ rows: [PhoneProject], since: Date?) -> (rows: [PhoneProject], divider: String?) {
        guard let since else { return (rows, nil) }
        let new = rows.filter { isNew($0, since: since) }, seen = rows.filter { !isNew($0, since: since) }
        guard !new.isEmpty, let first = seen.first else { return (rows, nil) }
        return (new + seen, first.key)
    }
    /// Projects with a commit that came after `since` and waits.
    static func newlyWaiting(_ projects: [PhoneProject], since: Date) -> Int {
        projects.filter { $0.group == .waiting && $0.changed && ($0.headAt ?? .distantPast) > since }.count
    }
    /// "Since your last visit: 2 newly live (1 by you), 1 failed, 3 new changes waiting"; nil when nothing happened.
    /// `own` are the keys of projects this app deployed itself since then.
    static func line(_ projects: [PhoneProject], since: Date, own: Set<String> = []) -> String? {
        let c = count(projects, since: since)
        let mine = projects.filter { own.contains($0.key) && !$0.failed && ($0.liveAt ?? .distantPast) > since }.count
        let waiting = newlyWaiting(projects, since: since)
        var parts: [String] = []
        if c.live > 0 {
            let live = L("\(c.live) newly live", "\(c.live) neu live")
            parts.append(mine == 0 ? live : mine == c.live ? live + L(" (by you)", " (von dir)") : live + L(" (\(mine) by you)", " (davon \(mine) von dir)"))
        }
        if c.failed > 0 { parts.append(L("\(c.failed) failed", "\(c.failed) fehlgeschlagen")) }
        if waiting > 0 { parts.append(plural(waiting, ("new change waiting", "neue Änderung wartet"), ("new changes waiting", "neue Änderungen warten"))) }
        return parts.isEmpty ? nil : L("Since your last visit: ", "Seit deinem letzten Besuch: ") + parts.joined(separator: ", ")
    }
}

/// What changed between two readings of the list. A host that was not read before has no news.
enum ListNews {
    static func changes(old: [PhoneProject], new: [PhoneProject]) -> (failed: [PhoneProject], fixed: [PhoneProject]) {
        let was = Dictionary(old.map { ($0.key, $0.failed) }, uniquingKeysWith: { a, _ in a })
        let read = Set(old.map(\.provider))
        return (new.filter { $0.failed && read.contains($0.provider) && was[$0.key] != true },
                new.filter { !$0.failed && !$0.building && was[$0.key] == true })
    }
}

/// The person's own note per project ("not on Fridays"), kept on this device and repeated before a deploy.
enum ProjectNotes {
    static let defaultsKey = "projectNotes", datesKey = "projectNotesAt"
    /// The longest note, in characters; the view shows a counter against it.
    static let limit = 300
    static func get(_ key: String, _ d: UserDefaults = .standard) -> String {
        (d.dictionary(forKey: defaultsKey) as? [String: String])?[key] ?? ""
    }
    /// Saved trimmed and at most `limit` long (trimmed again after the cut); an empty note is removed.
    static func set(_ text: String, for key: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        var all = (d.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
        var dates = (d.dictionary(forKey: datesKey) as? [String: Date]) ?? [:]
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { all[key] = nil; dates[key] = nil } else if all[key] != t { all[key] = t; dates[key] = now }
        d.set(all, forKey: defaultsKey); d.set(dates, forKey: datesKey)
    }
    /// When the note was last changed; nil for notes from before the date was kept.
    static func editedAt(_ key: String, _ d: UserDefaults = .standard) -> Date? {
        (d.dictionary(forKey: datesKey) as? [String: Date])?[key]
    }
    /// "Edited 3 days ago", "Edited today"; nil without a date.
    static func editedText(_ key: String, now: Date = Date(), calendar: Calendar = .current, _ d: UserDefaults = .standard) -> String? {
        guard let at = editedAt(key, d) else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return L("Edited today", "Heute geändert") }
        if days == 1 { return L("Edited yesterday", "Gestern geändert") }
        return L("Edited \(days) days ago", "Geändert vor \(days) Tagen")
    }
    /// Drops the notes of projects that are gone; called after a complete load.
    static func prune(keeping keys: Set<String>, _ d: UserDefaults = .standard) {
        let all = ((d.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]).filter { keys.contains($0.key) }
        let dates = ((d.dictionary(forKey: datesKey) as? [String: Date]) ?? [:]).filter { keys.contains($0.key) }
        d.set(all, forKey: defaultsKey); d.set(dates, forKey: datesKey)
    }
}

/// Words of caution in the question before a deploy. They never stop one.
enum DeployWarnings {
    /// A time to think twice, in the shape of a `window.json` rule of the Mac (docs/SAFE-DEPLOY.md). The Mac's own
    /// rules do not reach the phone; these are the two everybody means.
    /// From this hour on a Friday counts as late in the week: here and in the day's traffic light (`DayLight`).
    static let fridayFromHour = 16

    static func window(now: Date = Date(), calendar: Calendar = .current) -> String? {
        if holiday(now: now, calendar: calendar) { return L("It is a public holiday.", "Es ist ein Feiertag.") }
        let day = calendar.component(.weekday, from: now)    // 1 = Sunday
        if day == 1 || day == 7 { return L("It is the weekend.", "Es ist Wochenende.") }
        if day == 6 && calendar.component(.hour, from: now) >= fridayFromHour { return L("It is Friday after 4 pm.", "Es ist Freitag nach 16 Uhr.") }
        return nil
    }

    /// 25 and 26 December and 1 January: fixed dates, no region.
    static func holiday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.month, .day], from: now)
        return (c.month == 12 && (c.day == 25 || c.day == 26)) || (c.month == 1 && c.day == 1)
    }
    /// Between 22:00 and 6:00: nobody is around to watch a deploy.
    static func night(now: Date = Date(), calendar: Calendar = .current) -> String? {
        let h = calendar.component(.hour, from: now)
        return h >= 22 || h < 6 ? L("It is late at night.", "Es ist spät in der Nacht.") : nil
    }

    private static let migrationPattern = #"\b(migrat(e|es|ed|ion|ions)|migration|schema change|drop (table|column))"#

    /// A queue too big to look through in one go: 10 PRs or 20 commits wait.
    static let bigQueuePRs = 10, bigQueueCommits = 20

    /// A waiting project whose commit titles name a migration while a big queue waits behind it: worth a note, since
    /// the migration goes live with everything else. Titles only (the phone does not see files), so a hint, not a verdict.
    static func migrationInBigQueue(_ p: PhoneProject) -> Bool {
        guard (p.pendingPRs ?? 0) >= bigQueuePRs || (p.pendingCommits ?? 0) >= bigQueueCommits else { return false }
        return (p.pendingTitles ?? []).contains { $0.range(of: migrationPattern, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// What a commit title can point to; the words are separate, so a filter does not depend on them.
    enum Risk: CaseIterable {
        case migration, env, deps
        var text: String {
            switch self {
            case .migration: L("a database migration", "eine Datenbank-Migration")
            case .env: L("environment variables", "Umgebungsvariablen")
            case .deps: L("dependencies", "Abhängigkeiten")
            }
        }
    }
    /// Hints from the titles of the waiting commits (the phone does not see the changed files).
    static func riskKinds(_ titles: [String]) -> [Risk] {
        func hit(_ pattern: String) -> Bool {
            titles.contains { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        }
        var out: [Risk] = []
        if hit(migrationPattern) { out.append(.migration) }
        if hit(#"\.env\b|\benv(ironment)? var|umgebungsvariable"#) { out.append(.env) }
        if hit(#"lock ?file|package-lock|pnpm-lock|yarn\.lock|\b(bump|upgrade|update)s?\b.{0,30}\bdep(s|endenc)|^bump \S+ from \S+ to|abhängigkeit"#) { out.append(.deps) }
        return out
    }
    static func risks(_ titles: [String]) -> [String] { riskKinds(titles).map(\.text) }
    /// "a, b and c" in the language of the texts.
    static func joined(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + L(" and ", " und ") + items[items.count - 1]
    }

    /// For several projects at once: which of them have a note or a risky commit title (names only, no note text).
    static func many(_ all: [PhoneProject], _ d: UserDefaults = .standard) -> String? {
        let flagged = all.filter { !ProjectNotes.get($0.key, d).isEmpty || !risks($0.pendingTitles ?? []).isEmpty }
        return flagged.isEmpty ? nil : L("Look first (note or risky commit title): ", "Vorher ansehen (Notiz oder heikler Commit-Titel): ")
            + PhoneProject.nameList(flagged.map(\.shownName))
    }

    /// The lines added to the question; empty when there is nothing to say.
    static func lines(_ p: PhoneProject, now: Date = Date(), _ d: UserDefaults = .standard) -> [String] {
        var out: [String] = []
        if let w = window(now: now) ?? night(now: now) { out.append("⚠️ " + w) }
        let r = risks(p.pendingTitles ?? [])
        if !r.isEmpty { out.append("⚠️ " + L("Commit titles point to: ", "Commit-Titel deuten auf: ") + joined(r) + ".") }
        if migrationInBigQueue(p) {
            let n = max((p.pendingCommits ?? p.pendingPRs ?? 1) - 1, 1)
            out.append("⚠️ " + L("A migration goes live together with \(n) other commits.", "Eine Migration geht zusammen mit \(n) anderen Commits live."))
        }
        let note = ProjectNotes.get(p.key, d)
        if !note.isEmpty && !NameMask.on { out.append(L("Your note: ", "Deine Notiz: ") + note) }
        else if !note.isEmpty { out.append(L("You saved a note for this project.", "Zu diesem Projekt hast du eine Notiz gespeichert.")) }
        return out
    }
}

/// The last failed build log of a few projects, so it reads without a connection. Only the masked text is
/// kept, shortened, in a file that is protected until the first unlock and left out of backups.
enum LogCache {
    struct Entry: Codable { var deploy: String; var at: Date; var lines: [String]; var errorAt: Int?; var full: String }
    static let limit = 8, longest = 20_000
    nonisolated(unsafe) static var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("failed-logs.json")

    /// The decoded file, so a row's cause line does not read and decode every log at every redraw. Only while the
    /// file is unchanged: a wipe removes it from outside.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memory: (path: String, written: Date, entries: [String: Entry])?

    private static func all() -> [String: Entry] {
        lock.lock(); defer { lock.unlock() }
        guard let written = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { memory = nil; return [:] }
        if let m = memory, m.path == url.path, m.written == written { return m.entries }
        let entries = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        memory = (url.path, written, entries)
        return entries
    }
    private static func forget() { lock.lock(); memory = nil; lock.unlock() }
    static func save(_ log: BuildLog, project: String, deploy: String, now: Date = Date()) {
        var a = all()
        a[project] = Entry(deploy: deploy, at: now, lines: log.lines, errorAt: log.errorAt, full: String(log.full.suffix(longest)))
        if a.count > limit { for k in a.sorted(by: { $0.value.at < $1.value.at }).prefix(a.count - limit).map(\.key) { a[k] = nil } }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(a) else { return }
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, FileProtect.option()])
        #else
        try? data.write(to: url, options: [.atomic])
        #endif
        var u = url, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        forget()
    }
    /// The saved log of that deploy; with no deploy named, the project's saved one.
    static func load(_ project: String, deploy: String?) -> BuildLog? {
        guard let e = all()[project], deploy == nil || deploy == e.deploy else { return nil }
        return BuildLog(lines: e.lines, errorAt: e.errorAt, full: e.full, savedAt: e.at)
    }
    static func clear() { try? FileManager.default.removeItem(at: url); forget() }
    /// How many failure logs are saved (one per project, at most `limit`).
    static var count: Int { all().count }
}

/// Counts for the "Today" card: numbers only, no names.
struct TodaySummary: Equatable {
    var liveToday = 0, waiting = 0, waitingPRs = 0, building = 0, failed = 0

    init(_ projects: [PhoneProject], now: Date = Date(), calendar: Calendar = .current) {
        liveToday = projects.filter { p in p.liveAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }.count
        waiting = projects.waitingOnly.count
        waitingPRs = projects.waitingPRCount
        building = projects.filter(\.building).count
        failed = projects.filter(\.failed).count
    }
    var rows: [(String, Int)] {
        [(L("Projects live today", "Heute live gegangene Projekte"), liveToday), (L("Projects waiting", "Wartende Projekte"), waiting),
         (L("PRs waiting", "Wartende PRs"), waitingPRs), (L("Building now", "Bauen gerade"), building), (L("Failing now", "Derzeit fehlgeschlagen"), failed)]
    }
    var text: String { text() }
    /// The text to share: rows with 0 left out (but "failing: 0" is good news and stays), the time it was read,
    /// and a note on demo data.
    func text(asOf: Date? = nil, demo: Bool = false) -> String {
        var lines = [L("Deploy Center today", "Deploy Center heute")]
        if let at = asOf {
            let style = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)
            lines.append(L("As of ", "Stand ") + at.formatted(style))
        }
        if demo { lines.append(L("(demo data)", "(Demodaten)")) }
        let failedTitle = rows[rows.count - 1].0
        lines += rows.filter { $0.1 > 0 || $0.0 == failedTitle }.map { "\($0.0): \($0.1)" }
        return lines.joined(separator: "\n")
    }
}

/// Build minutes in words: "< 1 min", "12 min", "2 h 15 min".
enum BuildMinutes {
    static func text(seconds: Double) -> String {
        if seconds < 60 { return L("< 1 min", "< 1 Min.") }
        let m = Int(seconds / 60)
        if m < 60 { return L("\(m) min", "\(m) Min.") }
        let h = m / 60, r = m % 60
        let hours = L("\(h) h", "\(h) Std.")
        return r == 0 ? hours : hours + " " + L("\(r) min", "\(r) Min.")
    }
}
