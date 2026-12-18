// Deploy Center for iPhone — Sorting, "since your last visit", notes, warnings before a deploy and the saved
// failure log. No UI here: ios/Tests compiles this file.

import Foundation

/// The order inside each section of the list. The sections themselves stay.
enum ListSort: String, CaseIterable {
    case standard, name, recent, waiting, oldest, deployed
    static let defaultsKey = "listSort"
    var title: String {
        switch self {
        case .standard: L("Default", "Standard")
        case .name: L("By name", "Nach Name")
        case .recent: L("Last active", "Zuletzt aktiv")
        case .waiting: L("Most waiting", "Meiste wartende")
        case .oldest: L("Oldest change first", "Älteste Änderung zuerst")
        case .deployed: L("Last deployed", "Zuletzt deployt")
        }
    }
    func sorted(_ all: [PhoneProject]) -> [PhoneProject] {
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
        case .deployed:
            return all.sorted { a, b in
                let x = a.liveAt ?? .distantPast, y = b.liveAt ?? .distantPast
                return x != y ? x > y : PhoneProject.nameOrder(a, b)
            }
        case .waiting:
            return all.sorted { a, b in
                let x = (a.pendingCommits ?? 0, a.pendingPRs ?? 0), y = (b.pendingCommits ?? 0, b.pendingPRs ?? 0)
                return x != y ? x > y : PhoneProject.nameOrder(a, b)
            }
        }
    }
}

/// What happened since the list was last seen.
enum SinceVisit {
    static let defaultsKey = "lastSeenAt"
    static func count(_ projects: [PhoneProject], since: Date) -> (live: Int, failed: Int) {
        (projects.filter { !$0.failed && ($0.liveAt ?? .distantPast) > since }.count,
         projects.filter { $0.failed && ($0.latestAt ?? .distantPast) > since }.count)
    }
    /// "Since your last visit: 2 newly live, 1 failed"; nil when nothing happened.
    static func line(_ projects: [PhoneProject], since: Date) -> String? {
        let c = count(projects, since: since)
        var parts: [String] = []
        if c.live > 0 { parts.append(L("\(c.live) newly live", "\(c.live) neu live")) }
        if c.failed > 0 { parts.append(L("\(c.failed) failed", "\(c.failed) rot")) }
        return parts.isEmpty ? nil : L("Since your last visit: ", "Seit deinem letzten Besuch: ") + parts.joined(separator: ", ")
    }
}

/// The person's own note per project ("not on Fridays"), kept on this device and repeated before a deploy.
enum ProjectNotes {
    static let defaultsKey = "projectNotes"
    static func get(_ key: String, _ d: UserDefaults = .standard) -> String {
        (d.dictionary(forKey: defaultsKey) as? [String: String])?[key] ?? ""
    }
    static func set(_ text: String, for key: String, _ d: UserDefaults = .standard) {
        var all = (d.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        all[key] = t.isEmpty ? nil : String(text.prefix(300))
        d.set(all, forKey: defaultsKey)
    }
}

/// Words of caution in the question before a deploy. They never stop one.
enum DeployWarnings {
    /// A time to think twice, in the shape of a `window.json` rule of the Mac (docs/SAFE-DEPLOY.md). The Mac's own
    /// rules do not reach the phone; these are the two everybody means.
    static func window(now: Date = Date(), calendar: Calendar = .current) -> String? {
        let day = calendar.component(.weekday, from: now)    // 1 = Sunday
        if day == 1 || day == 7 { return L("It is the weekend.", "Es ist Wochenende.") }
        if day == 6 && calendar.component(.hour, from: now) >= 16 { return L("It is Friday after 4 pm.", "Es ist Freitag nach 16 Uhr.") }
        return nil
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

    /// Hints from the titles of the waiting commits (the phone does not see the changed files).
    static func risks(_ titles: [String]) -> [String] {
        func hit(_ pattern: String) -> Bool {
            titles.contains { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        }
        var out: [String] = []
        if hit(migrationPattern) { out.append(L("a database migration", "eine Datenbank-Migration")) }
        if hit(#"\.env\b|\benv(ironment)? var"#) { out.append(L("environment variables", "Umgebungsvariablen")) }
        if hit(#"lock ?file|package-lock|pnpm-lock|yarn\.lock|\b(bump|upgrade|update)s?\b.{0,30}\bdep(s|endenc)"#) { out.append(L("dependencies", "Abhängigkeiten")) }
        return out
    }

    /// For several projects at once: which of them have a note or a risky commit title (names only, no note text).
    static func many(_ all: [PhoneProject], _ d: UserDefaults = .standard) -> String? {
        let flagged = all.filter { !ProjectNotes.get($0.key, d).isEmpty || !risks($0.pendingTitles ?? []).isEmpty }
        return flagged.isEmpty ? nil : L("Look first (note or risky commit title): ", "Erst ansehen (Notiz oder heikler Commit-Titel): ")
            + PhoneProject.nameList(flagged.map(\.shownName))
    }

    /// The lines added to the question; empty when there is nothing to say.
    static func lines(_ p: PhoneProject, now: Date = Date(), _ d: UserDefaults = .standard) -> [String] {
        var out: [String] = []
        if let w = window(now: now) { out.append("⚠️ " + w) }
        let r = risks(p.pendingTitles ?? [])
        if !r.isEmpty { out.append("⚠️ " + L("Commit titles point to: ", "Commit-Titel deuten auf: ") + r.joined(separator: ", ") + ".") }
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

    private static func all() -> [String: Entry] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }
    static func save(_ log: BuildLog, project: String, deploy: String, now: Date = Date()) {
        var a = all()
        a[project] = Entry(deploy: deploy, at: now, lines: log.lines, errorAt: log.errorAt, full: String(log.full.suffix(longest)))
        if a.count > limit { for k in a.sorted(by: { $0.value.at < $1.value.at }).prefix(a.count - limit).map(\.key) { a[k] = nil } }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(a) else { return }
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: [.atomic])
        #endif
        var u = url, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }
    /// The saved log of that deploy; with no deploy named, the project's saved one.
    static func load(_ project: String, deploy: String?) -> BuildLog? {
        guard let e = all()[project], deploy == nil || deploy == e.deploy else { return nil }
        return BuildLog(lines: e.lines, errorAt: e.errorAt, full: e.full, savedAt: e.at)
    }
    static func clear() { try? FileManager.default.removeItem(at: url) }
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
        [(L("Live today", "Heute live"), liveToday), (L("Projects waiting", "Wartende Projekte"), waiting),
         (L("PRs waiting", "Wartende PRs"), waitingPRs), (L("Building", "Baut"), building), (L("Failed", "Fehlgeschlagen"), failed)]
    }
    var text: String { L("Deploy Center today", "Deploy Center heute") + "\n" + rows.map { "\($0.0): \($0.1)" }.joined(separator: "\n") }
}
