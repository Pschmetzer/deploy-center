// Deploy Center for iPhone — clients of an agency (IDEEN-74 R): which client a project belongs to, the list grouped by
// client with counts, the clients with failures first, a report that holds one client only, the same project name under
// two clients, Face ID before a sensitive client's projects show, and what an ended client leaves and what deleting its
// data removes. A client is a label kept on this iPhone per project; without one, the project's cost center from the Mac
// (cost-centers.json, `deploys cost-centers`) is its client, so the Mac's split of the bill and this list agree.
// Pure logic (Foundation only): ios/Tests checks it anywhere. Nothing here reads a key or starts anything.

import Foundation

enum Tenants {
    /// UserDefaults: [project key ("vercel/prj_…"): client label].
    static let labelsKey = "clientLabels"
    /// UserDefaults: the clients whose projects show only after Face ID (lower case).
    static let sensitiveKey = "clientsFaceID"
    static let maxLabel = 40
    /// The search term that shows one client: client:nord (German: kunde:nord).
    static let term = "client:"

    // MARK: The label (1133)

    /// A label as it may be kept: trimmed, one line, at most 40 characters; nil when empty.
    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(maxLabel))
    }

    static func labels(_ d: UserDefaults = .standard) -> [String: String] {
        (d.dictionary(forKey: labelsKey) as? [String: String]) ?? [:]
    }

    /// Sets or (with nil or an empty text) removes the label of <key>.
    static func set(_ label: String?, for key: String, _ d: UserDefaults = .standard) {
        var all = labels(d)
        all[key] = clean(label)
        d.set(all, forKey: labelsKey)
    }

    /// The client of a project: its own label, else its cost center; nil for none.
    static func client(key: String, labels: [String: String], center: String?) -> String? {
        clean(labels[key]) ?? clean(center)
    }

    /// Whether <client> is the one a client: term asks for (case and accents do not matter, a part is not enough).
    static func matches(_ client: String?, _ wanted: String) -> Bool {
        guard let c = client else { return false }
        return c.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// The search text that shows only <client>, quoted when it has a space.
    static func query(_ client: String) -> String {
        client.contains(where: \.isWhitespace) ? term + "\"" + client + "\"" : term + client
    }

    // MARK: The overview (1131, 1132, 1147)

    struct Item: Equatable { var client: String?; var failed = false; var waiting = false; var building = false }

    struct Group: Equatable {
        var name: String
        var projects = 0
        var failed = 0
        var waiting = 0
        var building = 0
    }

    static let none = "–"

    /// One group per client with its counts: clients with failures first (most first), then by name; projects without
    /// a client last under "–".
    static func groups(_ items: [Item]) -> [Group] {
        var by: [String: Group] = [:]
        for i in items {
            let n = i.client ?? none
            var g = by[n] ?? Group(name: n)
            g.projects += 1
            if i.failed { g.failed += 1 }
            if i.waiting { g.waiting += 1 }
            if i.building { g.building += 1 }
            by[n] = g
        }
        return by.values.sorted { a, b in
            if (a.name == none) != (b.name == none) { return b.name == none }
            if a.failed != b.failed { return a.failed > b.failed }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// The overview shows once there are two clients (one client is the whole list).
    static func shows(_ g: [Group]) -> Bool { g.filter { $0.name != none }.count >= 2 }

    /// "3 clients · 12 projects · 2 failed · 4 waiting"
    static func summary(_ g: [Group]) -> String {
        let clients = g.filter { $0.name != none }.count, projects = g.map(\.projects).reduce(0, +)
        var parts = [clients == 1 ? L("1 client", "1 Kunde") : L("\(clients) clients", "\(clients) Kunden"),
                     projects == 1 ? L("1 project", "1 Projekt") : L("\(projects) projects", "\(projects) Projekte")]
        let f = g.map(\.failed).reduce(0, +), w = g.map(\.waiting).reduce(0, +)
        if f > 0 { parts.append(L("\(f) failed", "\(f) fehlgeschlagen")) }
        if w > 0 { parts.append(L("\(w) waiting", "\(w) wartend")) }
        return parts.joined(separator: " · ")
    }

    /// The top line of an agency: the clients with a failure, most first. nil when none failed.
    static func failingLine(_ g: [Group]) -> String? {
        let bad = g.filter { $0.failed > 0 && $0.name != none }
        guard !bad.isEmpty else { return nil }
        let list = bad.map { "\($0.name) (\($0.failed))" }.joined(separator: ", ")
        return L("Clients with failures: ", "Kunden mit Fehlern: ") + list
    }

    /// One group's line for VoiceOver and the row.
    static func line(_ g: Group) -> String {
        var parts = [g.projects == 1 ? L("1 project", "1 Projekt") : L("\(g.projects) projects", "\(g.projects) Projekte")]
        if g.failed > 0 { parts.append(L("\(g.failed) failed", "\(g.failed) fehlgeschlagen")) }
        if g.building > 0 { parts.append(L("\(g.building) building", "\(g.building) baut")) }
        if g.waiting > 0 { parts.append(L("\(g.waiting) waiting", "\(g.waiting) wartend")) }
        return parts.joined(separator: " · ")
    }

    // MARK: A report for one client (1135, 1136)

    /// The deploys of <client> only. Strict: a deploy whose project has no client, or another, is left out, and so is
    /// its owner, cost center and account, so nothing of another client reaches the text.
    static func only(_ client: String, _ all: [WeeklyReport.Deploy], clientOf: (String) -> String?) -> [WeeklyReport.Deploy] {
        all.filter { matches(clientOf($0.project), client) }.map { d in
            var x = d
            x.account = nil
            x.center = nil
            return x
        }
    }

    /// The report for <client> alone (WeeklyReport.text over `only`), with "Covers: client X" in its header.
    static func report(_ client: String, _ all: [WeeklyReport.Deploy], clientOf: (String) -> String?, now: Date, zone: TimeZone,
                       options: WeeklyReport.Options = WeeklyReport.Options()) -> String {
        var o = options
        o.filters = [L("client ", "Kunde ") + client]
        return WeeklyReport.text(only(client, all, clientOf: clientOf), now: now, zone: zone, options: o)
    }

    // MARK: Mix-ups (1145)

    /// Project names that appear under two or more clients (sorted, each once): easy to deploy the wrong one.
    static func sameNames(_ rows: [(name: String, client: String?)]) -> [String] {
        var by: [String: Set<String>] = [:], shown: [String: String] = [:]
        for r in rows {
            let k = r.name.lowercased()
            by[k, default: []].insert((r.client ?? none).lowercased())
            if shown[k] == nil { shown[k] = r.name }
        }
        return by.filter { $0.value.count > 1 }.keys.sorted().compactMap { shown[$0] }
    }

    static func sameNameNote(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return L("The same name under more than one client: \(names.joined(separator: ", ")). Check the client before you deploy.",
                 "Derselbe Name bei mehr als einem Kunden: \(names.joined(separator: ", ")). Vor dem Deploy den Kunden prüfen.")
    }

    // MARK: Face ID for a sensitive client (1141)

    static func sensitive(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: sensitiveKey) ?? []) }

    static func setSensitive(_ client: String, _ on: Bool, _ d: UserDefaults = .standard) {
        var s = sensitive(d)
        if on { s.insert(client.lowercased()) } else { s.remove(client.lowercased()) }
        d.set(s.sorted(), forKey: sensitiveKey)
    }

    /// Whether showing only <client> asks for Face ID first: it is marked sensitive and was not opened in this session.
    static func needsFaceID(_ client: String, sensitive: Set<String>, opened: Set<String>) -> Bool {
        let c = client.lowercased()
        return sensitive.contains(c) && !opened.contains(c)
    }

    // MARK: Spotlight

    /// The label of each project (key → client) as the system search may show it: a sensitive client's name never goes
    /// into the system-wide index, so its projects carry none.
    static func spotlightLabels(_ rows: [(key: String, client: String?)], sensitive: Set<String>) -> [String: String] {
        var out: [String: String] = [:]
        for r in rows { if let c = r.client, !needsFaceID(c, sensitive: sensitive, opened: []) { out[r.key] = c } }
        return out
    }

    /// A typed client: term (<wanted>) is no way around that: it asks for <client>, and Face ID has not opened it.
    static func locked(_ client: String?, wanted: [String], sensitive: Set<String>, opened: Set<String>) -> Bool {
        guard let client else { return false }
        return needsFaceID(client, sensitive: sensitive, opened: opened) && wanted.contains { matches(client, $0) }
    }
}
