// Deploy Center for iPhone — more pure logic of the list: repository groups, snooze lengths, avatars, ages,
// recent searches, Markdown copy. No UI here: ios/Tests compiles this file.

import Foundation

/// Projects of one repository, for the "Group by repository" view of the list (IDEEN-72 A3).
enum RepoGroups {
    struct Group: Equatable { let repo: String; let projects: [PhoneProject]
        var commits: Int { projects.reduce(0) { $0 + ($1.pendingCommits ?? 0) } }
        static func == (a: Group, b: Group) -> Bool { a.repo == b.repo && a.projects.map(\.key) == b.projects.map(\.key) }
        /// "3 projects · 5 commits waiting"
        var line: String {
            let n = projects.count
            let p = n == 1 ? L("1 project", "1 Projekt") : L("\(n) projects", "\(n) Projekte")
            return commits > 0 ? p + " · " + (commits == 1 ? L("1 commit waiting", "1 Commit wartet") : L("\(commits) commits waiting", "\(commits) Commits warten")) : p
        }
    }
    static let noRepo = "—"
    static func groups(_ all: [PhoneProject]) -> [Group] {
        var order: [String] = [], by: [String: [PhoneProject]] = [:]
        for p in all { let r = p.repo ?? noRepo; if by[r] == nil { order.append(r) }; by[r, default: []].append(p) }
        // Waiting repositories first, then by name; the ones without a repository last.
        func waiting(_ r: String) -> Int { by[r]!.reduce(0) { $0 + ($1.pendingCommits ?? 0) } }
        let sorted = order.sorted { a, b in
            if (a == noRepo) != (b == noRepo) { return b == noRepo }
            return waiting(a) != waiting(b) ? waiting(a) > waiting(b) : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        return sorted.map { Group(repo: $0, projects: by[$0]!) }
    }
    static let collapsedKey = "collapsedRepos"
    static func collapsed(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: collapsedKey) ?? []) }
    static func toggle(_ repo: String, _ d: UserDefaults = .standard) {
        var c = collapsed(d); if c.remove(repo) == nil { c.insert(repo) }
        d.set(c.sorted(), forKey: collapsedKey)
    }
}

/// How long a project stays hidden (IDEEN-72 A11).
enum SnoozeLength: String, CaseIterable {
    case hour, tomorrow, week
    var title: String {
        switch self { case .hour: L("1 hour", "1 Stunde"); case .tomorrow: L("Until tomorrow", "Bis morgen"); case .week: L("1 week", "1 Woche") }
    }
    func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .hour: return now.addingTimeInterval(3600)
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        case .week: return calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(7 * 86400)
        }
    }
}
extension Snooze {
    static func hide(_ key: String, for length: SnoozeLength, now: Date = Date(), _ d: UserDefaults = .standard) {
        var all = active(now: now, d)
        all[key] = length.end(from: now)
        d.set(all, forKey: defaultsKey)
    }
    /// "2 hidden, the next comes back at 18:00"; nil with none.
    static func summary(_ active: [String: Date], now: Date = Date()) -> String? {
        guard let next = active.values.filter({ $0 > now }).min() else { return nil }
        let t = next.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        return L("\(active.count) hidden, the next comes back at \(t)", "\(active.count) ausgeblendet, das nächste kommt um \(t) zurück")
    }
}

/// A letter and a colour for a project without an icon: the same every time, no network (IDEEN-72 A16).
enum Avatar {
    static func letter(_ name: String) -> String {
        name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "?"
    }
    /// 0..<8, stable across launches (not Swift's seeded hash).
    static func colorIndex(_ key: String) -> Int {
        Int(key.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value } % 8)
    }
}

/// The age of the oldest waiting change, in words of caution (IDEEN-72 Nachtrag).
enum PendingAge {
    enum Level: Int { case fresh, aging, stale }
    static func level(_ since: Date?, now: Date = Date()) -> Level {
        guard let s = since else { return .fresh }
        let days = now.timeIntervalSince(s) / 86400
        return days >= 7 ? .stale : days >= 1 ? .aging : .fresh
    }
}

/// How fresh the list is, for the footer's colour.
enum Freshness {
    enum Level { case fresh, old, veryOld, never }
    static func level(_ at: Date?, now: Date = Date()) -> Level {
        guard let a = at else { return .never }
        let m = now.timeIntervalSince(a) / 60
        return m < 5 ? .fresh : m < 60 ? .old : .veryOld
    }
}

/// The last searches, newest first, no duplicates (apart from case), at most five.
enum RecentSearches {
    static let key = "recentSearches", limit = 5
    static func all(_ d: UserDefaults = .standard) -> [String] { d.stringArray(forKey: key) ?? [] }
    static func add(_ text: String, _ d: UserDefaults = .standard) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        var list = all(d).filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        list.insert(t, at: 0)
        d.set(Array(list.prefix(limit)), forKey: key)
    }
    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: key) }
}

/// The list as Markdown to paste into a chat or a ticket (names follow "Hide names").
enum ListMarkdown {
    static func text(_ all: [PhoneProject], now: Date = Date()) -> String {
        var lines = ["**" + ListHeadline.line(all) + "**", ""]
        for g in PhoneProject.Group.allCases {
            let rows = all.filter { $0.group == g }
            guard !rows.isEmpty else { continue }
            lines.append("### " + g.title)
            for p in rows {
                let w = p.changed ? " · " + (p.pendingCommits.map { $0 == 1 ? L("1 commit waiting", "1 Commit wartet") : L("\($0) commits waiting", "\($0) Commits warten") } ?? L("waiting", "wartet")) : ""
                lines.append("- \(p.shownName)\(w) (\(p.provider.rawValue))")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A one-line description of what the search or filter shows, for the empty state and VoiceOver.
enum QueryDescription {
    static func text(_ q: ListSearch) -> String {
        var parts = q.states.map { "is:" + $0 } + q.platforms.map { "platform:" + $0 } + q.repos.map { "repo:" + $0 }
        if !q.words.isEmpty { parts.append("“" + q.text + "”") }
        return parts.joined(separator: " ")
    }
}

/// The domain as a short chip text: no scheme, no "www.", no trailing slash.
enum DomainChip {
    static func text(_ domain: String?) -> String? {
        guard var d = domain?.trimmingCharacters(in: .whitespaces), !d.isEmpty else { return nil }
        for p in ["https://", "http://", "www."] where d.lowercased().hasPrefix(p) { d = String(d.dropFirst(p.count)) }
        while d.hasSuffix("/") { d.removeLast() }
        return d.isEmpty ? nil : d
    }
}

/// Putting hidden projects back, and the words of the toast after hiding (IDEEN-74 ui 61, 126).
extension Snooze {
    /// Writes the whole set again: the undo of "hide".
    static func restore(_ all: [String: Date], _ d: UserDefaults = .standard) {
        if all.isEmpty { d.removeObject(forKey: defaultsKey) } else { d.set(all, forKey: defaultsKey) }
    }
    /// Shows one project again.
    static func show(_ key: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        var all = active(now: now, d)
        all[key] = nil
        restore(all, d)
    }
}
enum ListToast {
    static func hidden(_ name: String, _ length: SnoozeLength = .tomorrow) -> String {
        switch length {
        case .hour: return L("\(name) hidden for 1 hour", "\(name) 1 Stunde ausgeblendet")
        case .tomorrow: return L("\(name) hidden until tomorrow", "\(name) bis morgen ausgeblendet")
        case .week: return L("\(name) hidden for 1 week", "\(name) 1 Woche ausgeblendet")
        }
    }
}

/// How long the first read has taken: after 10 s a hint, after 30 s a way out (IDEEN-74 ui 147, 148).
enum SlowLoad: Int, Comparable {
    case normal, slow, stuck
    static func < (a: SlowLoad, b: SlowLoad) -> Bool { a.rawValue < b.rawValue }
    static func stage(seconds: TimeInterval) -> SlowLoad { seconds >= 30 ? .stuck : seconds >= 10 ? .slow : .normal }
}


/// Words for "deploy all" and the selection toasts (IDEEN-74 ui 19, 101).
extension ListToast {
    static func pinned(_ n: Int) -> String { L("\(n) pinned", "\(n) angeheftet") }
    static func hiddenCount(_ n: Int) -> String { L("\(n) hidden until tomorrow", "\(n) bis morgen ausgeblendet") }
}
extension Pins {
    /// Writes the whole set again: the undo of "pin".
    static func restore(_ keys: Set<String>, _ d: UserDefaults = .standard) { d.set(keys.sorted(), forKey: defaultsKey) }
}
enum DeployAllLabel {
    /// "Deploy all 2 waiting on Render …": names the host when a host filter is on.
    static func text(_ n: Int, host: String?) -> String {
        if let h = host { return L("Deploy all \(n) waiting on \(h) …", "Alle \(n) wartenden auf \(h) deployen …") }
        return L("Deploy all \(n) waiting …", "Alle \(n) wartenden deployen …")
    }
}
