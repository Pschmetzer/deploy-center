// Deploy Center for iPhone — The notes' history (an inbox with read / unread), the evening summary and the
// hint that a project waits for too long. Pure logic (no UIKit, no UserNotifications), so ios/Tests can check it.

import Foundation

/// What this iPhone told the person, kept on the device: a short list with read / unread. Never leaves the device,
/// never holds more than `limit` entries and is cleared with the other data of the app.
struct NoteInbox: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var id: String          // note id + time: the same news twice stays two entries
        var kind: String        // "failed", "waiting", "live", "recovered", "queued", "summary", ...
        var text: String
        var project: String?    // project key, if any
        var at: Date
        var read = false
    }
    static let limit = 100, defaultsKey = "noteInbox"
    var entries: [Entry] = []

    var unread: Int { entries.filter { !$0.read }.count }

    mutating func add(noteId: String?, text: String, project: String?, at: Date = Date()) {
        let kind = (noteId ?? "").split(separator: ":").first.map(String.init) ?? "news"
        entries.insert(Entry(id: (noteId ?? "note") + "@" + String(Int(at.timeIntervalSince1970)), kind: kind, text: text, project: project, at: at), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }
    /// `add`, unless this news stands in the history of that day already (a silenced one comes with every fetch).
    mutating func keep(noteId: String, text: String, project: String?, at: Date = Date(), calendar: Calendar = .current) {
        guard !entries.contains(where: { $0.id.hasPrefix(noteId + "@") && calendar.isDate($0.at, inSameDayAs: at) }) else { return }
        add(noteId: noteId, text: text, project: project, at: at)
    }
    /// Entries older than `days` are dropped (the inbox is a short memory, not an archive).
    mutating func prune(now: Date = Date(), days: Int = 30) {
        entries.removeAll { now.timeIntervalSince($0.at) > Double(days) * 86400 }
    }
    mutating func clear() { entries = [] }
    /// "failed" shows failures only; nil shows all.
    func filtered(kind: String?) -> [Entry] { kind == nil ? entries : entries.filter { $0.kind == kind } }
    /// The same, and with `unreadOnly` only what was not read yet ("Unread" in the picker; "live" is a kind like "failed").
    func filtered(kind: String?, unreadOnly: Bool) -> [Entry] { filtered(kind: kind).filter { !unreadOnly || !$0.read } }
    /// Entries grouped by calendar day, newest day first.
    func byDay(kind: String? = nil, matching text: String = "", calendar: Calendar = .current) -> [(day: Date, entries: [Entry])] {
        let g = Dictionary(grouping: searched(text, kind: kind)) { calendar.startOfDay(for: $0.at) }
        return g.keys.sorted(by: >).map { ($0, g[$0]!) }
    }
    /// What the history shows, by the kind of note.
    enum Shown: CaseIterable {
        case all, failures, live, waiting
        var title: String {
            switch self {
            case .all: return L("All", "Alle")
            case .failures: return L("Failures", "Fehler")
            case .live: return L("Live", "Live")
            case .waiting: return L("Waiting", "Wartend")
            }
        }
        func holds(_ kind: String) -> Bool {
            switch self {
            case .all: return true
            case .failures: return kind == "failed"
            case .live: return kind == "live" || kind == "recovered"
            case .waiting: return kind == "waiting" || kind == "queued"
            }
        }
    }
    mutating func markAllRead() { for i in entries.indices { entries[i].read = true } }
    mutating func markRead(_ id: String) { if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].read = true } }
    mutating func remove(_ id: String) { entries.removeAll { $0.id == id } }
    /// A tapped notification: its entries are read; one posted without an id is found by its project, newest first (IDEEN-74 ui 1581).
    mutating func markRead(noteIdentifier: String, project: String?) {
        var hit = false
        for i in entries.indices where entries[i].id.hasPrefix(noteIdentifier + "@") { entries[i].read = true; hit = true }
        if !hit, let project, let i = entries.firstIndex(where: { $0.project == project && !$0.read }) { entries[i].read = true }
    }

    static func load(_ d: UserDefaults = .standard) -> NoteInbox {
        // A damaged or foreign value is dropped instead of crashing.
        d.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(NoteInbox.self, from: $0) } ?? NoteInbox()
    }
    func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.defaultsKey) }
    }
    /// The unread count, or nil when a saved history cannot be read: Settings shows "–" then, not 0 (IDEEN-74 ui 1249).
    static func unreadIfReadable(_ d: UserDefaults = .standard) -> Int? {
        guard let data = d.data(forKey: defaultsKey) else { return 0 }
        return (try? JSONDecoder().decode(NoteInbox.self, from: data))?.unread
    }
}

/// The evening note: what went live today, and what still waits or failed. Counts only, no project names.
enum EveningSummary {
    static let onKey = "eveningOn", timeKey = "eveningTime", id = "evening-summary"
    static let defaultTime = 18 * 60
    /// Nil when there is nothing to tell.
    static func text(live: Int, waiting: Int, failed: Int, asOf: String) -> String? {
        var parts: [String] = []
        if live > 0 { parts.append(L("Live today: \(live)", "Heute live: \(live)")) }
        if waiting > 0 { parts.append(L("Waiting: \(waiting)", "Wartend: \(waiting)")) }
        if failed > 0 { parts.append(L("Failed: \(failed)", "Fehlgeschlagen: \(failed)")) }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: ", ") + " " + L("(as of \(asOf))", "(Stand \(asOf))")
    }
    /// Projects whose live deploy started on the calendar day of `now`.
    static func liveToday(_ liveAts: [Date?], now: Date = Date(), calendar: Calendar = .current) -> Int {
        liveAts.filter { $0.map { calendar.isDate($0, inSameDayAs: now) } ?? false }.count
    }
}

/// A project whose changes have waited for more than a day: told once per day and project.
enum StaleWaiting {
    static let after: TimeInterval = 24 * 3600
    static let notedKey = "staleNoted"
    static func stale(oldestPendingAt: Date?, now: Date = Date()) -> Bool {
        oldestPendingAt.map { now.timeIntervalSince($0) >= after } ?? false
    }
    /// True the first time for this project on this day.
    static func take(_ key: String, now: Date = Date(), calendar: Calendar = .current, _ d: UserDefaults = .standard) -> Bool {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        let tag = "\(key)@\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
        var seen = d.stringArray(forKey: notedKey) ?? []
        if seen.contains(tag) { return false }
        seen.append(tag)
        d.set(Array(seen.suffix(50)), forKey: notedKey)
        return true
    }
}

/// The likely cause of the last failure of a project, kept for a day so that Siri can say it without a network call.
enum CauseMemo {
    static let key = "causeMemo", maxAge: TimeInterval = 24 * 3600, limit = 30
    private struct Item: Codable { var key: String; var text: String; var at: Date }
    static func set(_ project: String, _ text: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        var all = load(d).filter { $0.key != project }
        all.append(Item(key: project, text: text, at: now))
        if let data = try? JSONEncoder().encode(Array(all.suffix(limit))) { d.set(data, forKey: key) }
    }
    static func get(_ project: String, now: Date = Date(), _ d: UserDefaults = .standard) -> String? {
        load(d).first { $0.key == project && now.timeIntervalSince($0.at) < maxAge }?.text
    }
    private static func load(_ d: UserDefaults) -> [Item] {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
    }
}

/// A project that is still red hours after it failed: one reminder, then silence until it has recovered.
enum FailureReminder {
    static let after: TimeInterval = 2 * 3600
    static let notedKey = "failureReminded"
    /// `since`: when the newest attempt started. Only a failed project that has stayed failed counts.
    static func due(failed: Bool, since: Date?, now: Date = Date()) -> Bool {
        guard failed, let since else { return false }
        return now.timeIntervalSince(since) >= after
    }
    /// True the first time for this failed deploy.
    static func take(_ deployId: String, _ d: UserDefaults = .standard) -> Bool {
        var seen = d.stringArray(forKey: notedKey) ?? []
        if seen.contains(deployId) { return false }
        seen.append(deployId)
        d.set(Array(seen.suffix(50)), forKey: notedKey)
        return true
    }
}

/// "Mute for an hour": a shorter pause than "for today". Held as the time it ends.
enum MuteHour {
    static func until(from now: Date = Date()) -> Date { now.addingTimeInterval(3600) }
    /// "Mute for today": until the start of tomorrow, in this device's calendar.
    static func tomorrow(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    }
    /// The later of the two ends wins, so a short mute never shortens a longer one.
    static func extend(current: Date?, with new: Date) -> Date { max(current ?? .distantPast, new) }
}

/// A summary note falls silent when its time lies inside the quiet hours.
enum SummaryRules {
    static func allowed(minute: Int, quietOn: Bool, from: Int, to: Int) -> Bool {
        !(quietOn && QuietHours.contains(minute, from: from, to: to))
    }
}

extension Review.Stats {
    /// The review as plain text to share; counts only, no project names.
    func text(year: Int, recovery: TimeInterval?) -> String {
        var lines = [L("Deploy review \(year)", "Deploy-Rückblick \(year)"),
                     L("Deploys: \(deploys), failed: \(failures)", "Deploys: \(deploys), fehlgeschlagen: \(failures)"),
                     L("Longest streak without a failure: ", "Längste Serie ohne Fehler: ") + plural(cleanStreak, ("day", "Tag"), ("days", "Tage"))]
        if let r = recovery { lines.append(L("A failure usually lasts ", "Ein Fehler dauert meist ") + Recovery.words(r)) }
        return lines.joined(separator: "\n")
    }
}
