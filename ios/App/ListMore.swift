// Deploy Center for iPhone — more pure logic of the list: repository groups, snooze lengths, avatars, ages,
// recent searches, Markdown copy. No UI here: ios/Tests compiles this file.

import Foundation

/// Projects of one repository, for the "Group by repository" view of the list (IDEEN-72 A3).
enum RepoGroups {
    struct Group: Equatable { let repo: String; let projects: [PhoneProject]
        var commits: Int { projects.reduce(0) { $0 + ($1.pendingCommits ?? 0) } }
        var failed: Int { projects.filter(\.failed).count }
        var building: Int { projects.filter(\.building).count }
        static func == (a: Group, b: Group) -> Bool { a.repo == b.repo && a.projects.map(\.key) == b.projects.map(\.key) }
        /// "3 projects · 1 failed · 5 commits waiting": a collapsed group still tells of a failure.
        var line: String {
            var parts = [plural(projects.count, ("project", "Projekt"), ("projects", "Projekte"))]
            if failed > 0 { parts.append(L("\(failed) failed", "\(failed) fehlgeschlagen")) }
            if building > 0 { parts.append(L("\(building) building", "\(building) bauen")) }
            if commits > 0 { parts.append(plural(commits, ("commit waiting", "Commit wartet"), ("commits waiting", "Commits warten"))) }
            return parts.joined(separator: " · ")
        }
    }
    static let noRepo = "—"
    static func groups(_ all: [PhoneProject]) -> [Group] {
        var order: [String] = [], by: [String: [PhoneProject]] = [:]
        for p in all { let r = p.repo ?? noRepo; if by[r] == nil { order.append(r) }; by[r, default: []].append(p) }
        // Repositories with a failed project first, then waiting ones, then by name; the ones without a repository last.
        func waiting(_ r: String) -> Int { by[r]!.reduce(0) { $0 + ($1.pendingCommits ?? 0) } }
        func failing(_ r: String) -> Bool { by[r]!.contains(where: \.failed) }
        let sorted = order.sorted { a, b in
            if (a == noRepo) != (b == noRepo) { return b == noRepo }
            if failing(a) != failing(b) { return failing(a) }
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
    /// Forgets collapsed repositories that no project has any more (renamed or deleted).
    static func prune(keeping repos: Set<String>, _ d: UserDefaults = .standard) {
        d.set(collapsed(d).filter { repos.contains($0) }.sorted(), forKey: collapsedKey)
    }
}

/// How long a project stays hidden (IDEEN-72 A11).
/// "Until Monday" is not among `allCases`: `available(now:)` offers it from Friday to Sunday.
enum SnoozeLength: String, CaseIterable {
    case hour, tomorrow, week, monday
    static var allCases: [SnoozeLength] { [.hour, .tomorrow, .week] }
    /// "Until tomorrow morning" ends at this hour of the next day.
    static let morningHour = 7
    var title: String {
        switch self {
        case .hour: L("1 hour", "1 Stunde"); case .tomorrow: L("Until tomorrow morning", "Bis morgen früh"); case .week: L("1 week", "1 Woche")
        case .monday: L("Until Monday", "Bis Montag")
        }
    }
    /// The lengths to offer now: with "Until Monday" from Friday to Sunday.
    static func available(now: Date = Date(), calendar: Calendar = .current) -> [SnoozeLength] {
        [6, 7, 1].contains(calendar.component(.weekday, from: now)) ? allCases + [.monday] : allCases
    }
    func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .hour: return now.addingTimeInterval(3600)
        case .tomorrow:
            // 7:00 the next day, not midnight: hidden in the evening, it stays quiet through the night (list, widgets, notes).
            let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            return next.flatMap { calendar.date(bySettingHour: Self.morningHour, minute: 0, second: 0, of: $0) } ?? now.addingTimeInterval(86400)
        case .week: return calendar.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86400)
        case .monday:
            let next = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0, weekday: 2), matchingPolicy: .nextTime)
            return next ?? now.addingTimeInterval(3 * 86400)
        }
    }
}
extension Snooze {
    static func hide(_ key: String, for length: SnoozeLength, now: Date = Date(), calendar: Calendar = .current, _ d: UserDefaults = .standard) {
        var all = active(now: now, d)
        all[key] = length.end(from: now, calendar: calendar)
        d.set(all, forKey: defaultsKey)
    }
    /// "2 hidden, the next comes back at 18:00", "1 hidden, back Mon 09:00"; nil with none. `only` limits the count to
    /// the projects the list has, so the list and its button name the same number.
    static func summary(_ active: [String: Date], only: Set<String>? = nil, now: Date = Date(), calendar: Calendar = .current) -> String? {
        let shown = active.filter { $0.value > now && (only?.contains($0.key) ?? true) }
        guard let next = shown.values.min() else { return nil }
        let style = calendar.isDate(next, inSameDayAs: now)
            ? Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)
            : Date.FormatStyle(date: .omitted, time: .shortened).weekday(.abbreviated).locale(appLocale)
        var st = style; st.timeZone = calendar.timeZone
        let t = next.formatted(st)
        if shown.count == 1 { return L("1 hidden, back at \(t)", "1 ausgeblendet, kommt um \(t) zurück") }
        return L("\(shown.count) hidden, the next comes back at \(t)", "\(shown.count) ausgeblendet, das nächste kommt um \(t) zurück")
    }
}

/// A letter and a colour for a project without an icon: the same every time, no network (IDEEN-72 A16).
enum Avatar {
    /// The first letter or digit, as one character ("ß" stays one). While names are hidden, the stand-in's code
    /// gives the letter ("Project K7Q" → "K"), so avatars still differ.
    static func letter(_ name: String, masked: Bool = NameMask.on) -> String {
        var n = Substring(name)
        if masked { for p in ["Project ", "Projekt "] where n.hasPrefix(p) { n = n.dropFirst(p.count) } }
        return n.first(where: { $0.isLetter || $0.isNumber }).map { first(String($0).uppercased()) } ?? "?"
    }
    private static func first(_ s: String) -> String { s.first.map(String.init) ?? s }
    /// Two letters from the starts of words ("@acme/shop-web" → "SW", "web-admin" → "WA"); one word gives one letter.
    static func initials(_ name: String) -> String {
        let base = name.split(separator: "/").last.map(String.init) ?? name
        let words = base.split(whereSeparator: { !($0.isLetter || $0.isNumber) })
        let letters = words.prefix(2).compactMap { $0.first }.map { first(String($0).uppercased()) }
        return letters.isEmpty ? letter(name, masked: false) : letters.joined()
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
    /// The age in words, so it is not told by colour alone (VoiceOver); nil while fresh.
    static func note(_ since: Date?, now: Date = Date()) -> String? {
        switch level(since, now: now) {
        case .stale: L("waiting over a week", "wartet über eine Woche")
        case .aging: L("waiting over a day", "wartet über einen Tag")
        case .fresh: nil
        }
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
    /// What the footer adds, so "very old" is not told by colour alone.
    static func note(_ level: Level) -> String { level == .veryOld ? L(" (old)", " (alt)") : "" }
}

/// The last searches, newest first, no duplicates (apart from case), at most five.
enum RecentSearches {
    static let key = "recentSearches", limit = 5
    static func all(_ d: UserDefaults = .standard) -> [String] { d.stringArray(forKey: key) ?? [] }
    /// Not kept while names are hidden (`masked`): a search can hold a real name.
    static func add(_ text: String, masked: Bool = false, _ d: UserDefaults = .standard) {
        guard !masked else { return }
        let t = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard t.count >= 2 else { return }
        var list = all(d).filter { same($0, t) == false }
        list.insert(t, at: 0)
        d.set(Array(list.prefix(limit)), forKey: key)
    }
    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: key) }
    /// The same search apart from case and the order of its terms.
    static func same(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> [String] { s.lowercased().split(whereSeparator: \.isWhitespace).map(String.init).sorted() }
        return norm(a) == norm(b)
    }
}

/// The list as Markdown to paste into a chat or a ticket (names follow "Hide names").
enum ListMarkdown {
    /// `onlyChanged` puts the up-to-date projects on one line ("12 more up to date").
    static func text(_ all: [PhoneProject], now: Date = Date(), onlyChanged: Bool = false, masked: Bool = NameMask.on) -> String {
        let t = now.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        var lines = ["**" + ListHeadline.line(all) + "**", "_" + L("As of \(t)", "Stand \(t)") + "_", ""]
        for g in PhoneProject.Group.allCases {
            let rows = all.filter { $0.group == g }
            guard !rows.isEmpty else { continue }
            lines.append("### " + g.title)
            if onlyChanged && g == .live {
                lines.append(L("\(rows.count) more up to date", "\(rows.count) weitere aktuell")); lines.append(""); continue
            }
            for p in rows {
                let w = p.changed ? " · " + (p.pendingCommits.map { plural($0, ("commit waiting", "Commit wartet"), ("commits waiting", "Commits warten")) } ?? L("waiting", "wartet")) : ""
                let state = g == .attention ? " · " + (p.failed ? L("failed", "fehlgeschlagen") : L("building", "baut")) : ""
                let name = escape(masked ? NameMask.alias(p.key) : p.name)
                let shown = masked ? name : DomainChip.url(p.domain).map { "[\(name)](\($0))" } ?? name
                lines.append("- \(shown)\(state)\(w) (\(p.provider.rawValue))")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// A name as plain text in Markdown: `_`, `*`, `[` and friends are escaped.
    static func escape(_ s: String) -> String {
        var out = ""
        for c in s { if "\\`*_[]()#<>|~".contains(c) { out.append("\\") }; out.append(c) }
        return out
    }
}

/// A one-line description of what the search or filter shows, for the empty state and VoiceOver.
enum QueryDescription {
    static func text(_ q: ListSearch) -> String {
        var parts = q.states.map { "is:" + $0 } + q.platforms.map { "platform:" + $0 } + q.repos.map { "repo:" + $0 }
        if !q.words.isEmpty { parts.append("“" + q.text + "”") }
        return parts.joined(separator: " ")
    }
    /// The same to be read aloud: terms in words ("is:failed" → "failed builds"), negated ones with "not".
    static func spoken(_ q: ListSearch) -> String {
        func say(_ term: String) -> String { ListSearch.explain(term) ?? term }
        var parts = (q.states.map { "is:" + $0 } + q.platforms.map { "platform:" + $0 } + q.repos.map { "repo:" + $0 }).map(say)
        parts += (q.notStates.map { "is:" + $0 } + q.notPlatforms.map { "platform:" + $0 } + q.notRepos.map { "repo:" + $0 }).map { L("not ", "nicht ") + say($0) }
        if !q.words.isEmpty { parts.append("“" + q.text + "”") }
        return parts.joined(separator: ", ")
    }
    /// Why the search may find nothing: a typo in a term, or `repo:` while names are hidden.
    static func hint(_ q: ListSearch, masked: Bool) -> String? {
        if let u = q.unknownTerms.first { return L("Unknown filter: \(u)", "Unbekannter Filter: \(u)") }
        if masked && !(q.repos.isEmpty && q.notRepos.isEmpty) {
            return L("Repositories are hidden while “Hide names” is on.", "Repositories sind verborgen, solange „Namen ausblenden“ an ist.")
        }
        return nil
    }
}

/// The domain as a short chip text: no scheme, no "www.", no path, no port, lower case, Unicode instead of Punycode.
enum DomainChip {
    static func text(_ domain: String?) -> String? {
        guard var d = domain?.trimmingCharacters(in: .whitespaces).lowercased(), !d.isEmpty else { return nil }
        for p in ["https://", "http://", "www."] where d.hasPrefix(p) { d = String(d.dropFirst(p.count)) }
        if let slash = d.firstIndex(of: "/") { d = String(d[..<slash]) }
        if let colon = d.firstIndex(of: ":") { d = String(d[..<colon]) }
        d = d.split(separator: ".", omittingEmptySubsequences: false).map { Punycode.label(String($0)) }.joined(separator: ".")
        return d.isEmpty ? nil : d
    }
    /// A link for the Markdown copy: the domain with https:// unless it has a scheme.
    static func url(_ domain: String?) -> String? {
        guard let d = domain?.trimmingCharacters(in: .whitespaces), !d.isEmpty, !d.contains(" "), !d.contains(")") else { return nil }
        return d.lowercased().hasPrefix("http") ? d : "https://" + d
    }
}

/// RFC 3492, decoding only: "xn--bcher-kva" → "bücher". A label that does not decode stays as it is.
enum Punycode {
    static func label(_ s: String) -> String {
        guard s.hasPrefix("xn--") else { return s }
        return decode(String(s.dropFirst(4))) ?? s
    }
    static func decode(_ input: String) -> String? {
        let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700
        var n = 128, i = 0, bias = 72
        var output: [Unicode.Scalar] = []
        var rest = Substring(input)
        if let dash = input.lastIndex(of: "-") {
            for c in input[..<dash].unicodeScalars { guard c.isASCII else { return nil }; output.append(c) }
            rest = input[input.index(after: dash)...]
        }
        func digit(_ c: Unicode.Scalar) -> Int? {
            switch c.value { case 48...57: Int(c.value) - 22; case 65...90: Int(c.value) - 65; case 97...122: Int(c.value) - 97; default: nil }
        }
        func adapt(_ delta: Int, _ count: Int, _ first: Bool) -> Int {
            var d = first ? delta / damp : delta / 2, k = 0
            d += d / count
            while d > ((base - tMin) * tMax) / 2 { d /= base - tMin; k += base }
            return k + (base - tMin + 1) * d / (d + skew)
        }
        var scalars = rest.unicodeScalars.makeIterator()
        var next = scalars.next()
        while next != nil {
            let old = i; var w = 1, k = base
            while true {
                guard let c = next, let dgt = digit(c) else { return nil }
                next = scalars.next()
                guard dgt <= (Int.max - i) / w else { return nil }
                i += dgt * w
                let t = k <= bias ? tMin : k >= bias + tMax ? tMax : k - bias
                if dgt < t { break }
                guard w <= Int.max / (base - t) else { return nil }
                w *= base - t; k += base
            }
            bias = adapt(i - old, output.count + 1, old == 0)
            n += i / (output.count + 1); i %= output.count + 1
            guard let u = Unicode.Scalar(n) else { return nil }
            output.insert(u, at: i); i += 1
        }
        var s = ""; s.unicodeScalars.append(contentsOf: output)
        return s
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
        case .tomorrow: return L("\(name) hidden until tomorrow morning", "\(name) bis morgen früh ausgeblendet")
        case .week: return L("\(name) hidden for 1 week", "\(name) 1 Woche ausgeblendet")
        case .monday: return L("\(name) hidden until Monday", "\(name) bis Montag ausgeblendet")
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
    static func hiddenCount(_ n: Int) -> String { L("\(n) hidden until tomorrow morning", "\(n) bis morgen früh ausgeblendet") }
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

/// What the selection sheet's buttons say (IDEEN-74 ui 308, 317, 320–322, 325, 326). Up-to-date projects are left out of
/// the deploy: building the same commit again costs build minutes and changes nothing.
struct SelectionPlan {
    let picked: [PhoneProject]
    /// Can start now and has something new.
    let ready: [PhoneProject]
    /// Could start, but is up to date.
    let current: Int
    /// Cannot start now (offline, building, no Git source …).
    let blocked: [PhoneProject]
    let waiting: [PhoneProject]
    private let reason: String?

    init(_ picked: [PhoneProject], canDeploy: (PhoneProject) -> Bool, reason: (PhoneProject) -> String? = { _ in nil }) {
        self.picked = picked
        let can = picked.filter(canDeploy)
        ready = can.filter { !$0.upToDate }
        current = can.count - ready.count
        blocked = picked.filter { !canDeploy($0) }
        waiting = picked.filter { $0.group == .waiting }
        self.reason = blocked.first.flatMap(reason)
    }
    /// The sheet's title: how many are chosen, once there are any.
    var title: String { picked.isEmpty ? L("Select projects", "Projekte auswählen") : L("\(picked.count) selected", "\(picked.count) ausgewählt") }
    var deployTitle: String {
        current > 0 ? L("Deploy \(ready.count) … (\(current) up to date)", "\(ready.count) deployen … (\(current) aktuell)")
            : L("Deploy \(ready.count) …", "\(ready.count) deployen …")
    }
    /// "Pin 3", or "Unpin 3" when every chosen one is pinned already.
    func pinTitle(pinned: Set<String>) -> String {
        allPinned(pinned) ? L("Unpin \(picked.count)", "\(picked.count) nicht mehr anheften") : L("Pin \(picked.count)", "\(picked.count) anheften")
    }
    func allPinned(_ pinned: Set<String>) -> Bool { !picked.isEmpty && picked.allSatisfy { pinned.contains($0.key) } }
    var hideTitle: String { L("Hide \(waiting.count) waiting", "\(waiting.count) wartende ausblenden") }
    /// Why fewer than chosen go live, in one line; nil when every chosen one can.
    var note: String? {
        if !blocked.isEmpty {
            let n = L("\(blocked.count) can't be deployed", "\(blocked.count) nicht deploybar")
            return reason.map { n + ": " + $0 } ?? n
        }
        if ready.isEmpty && current > 0 { return L("All selected are up to date.", "Alle gewählten sind aktuell.") }
        return nil
    }
}
extension ListToast {
    /// "3 hidden for 1 week": the selection sheet's hide, for any length.
    static func hiddenCount(_ n: Int, _ length: SnoozeLength) -> String {
        switch length {
        case .hour: return L("\(n) hidden for 1 hour", "\(n) für 1 Stunde ausgeblendet")
        case .tomorrow: return hiddenCount(n)
        case .week: return L("\(n) hidden for 1 week", "\(n) für 1 Woche ausgeblendet")
        case .monday: return L("\(n) hidden until Monday", "\(n) bis Montag ausgeblendet")
        }
    }
    static func unpinned(_ n: Int) -> String { L("\(n) unpinned", "\(n) nicht mehr angeheftet") }
}

/// The order and filter of a project's open pull requests (IDEEN-74 ui 279, 281, 287).
enum PullOrder: String, CaseIterable {
    case newest, oldest, failedFirst
    var title: String {
        switch self {
        case .newest: L("Newest first", "Neueste zuerst")
        case .oldest: L("Oldest first", "Älteste zuerst")
        case .failedFirst: L("Failed checks first", "Rote Checks zuerst")
        }
    }
    /// "dependabot[bot]", "renovate[bot]": GitHub marks app accounts this way.
    static func isBot(_ author: String) -> Bool { author.lowercased().hasSuffix("[bot]") }
    static func arranged(_ pulls: [OpenPull], _ order: PullOrder, hideBots: Bool) -> [OpenPull] {
        let list = hideBots ? pulls.filter { !isBot($0.author) } : pulls
        func rank(_ c: OpenPull.Checks?) -> Int { c == .failed ? 0 : c == .running ? 1 : 2 }
        switch order {
        case .newest: return list.sorted { $0.number > $1.number }
        case .oldest: return list.sorted { $0.number < $1.number }
        case .failedFirst: return list.sorted { rank($0.checks) != rank($1.checks) ? rank($0.checks) < rank($1.checks) : $0.number > $1.number }
        }
    }
    /// A title with the project's name replaced by its stand-in, for "Hide names".
    static func masked(_ title: String, name: String, alias: String) -> String {
        name.isEmpty ? title : title.replacingOccurrences(of: name, with: alias, options: .caseInsensitive)
    }
}
