// Deploy Center for iPhone — the list's helpers of IDEEN-74 ui part A (first half): first deploys, pin order, snooze
// wake-up, same changes as shown, the auto-deploy hint, long groups. No UI here: ios/Tests compiles this file.

import Foundation

extension DeployAllLabel {
    /// The shortcut for exactly one waiting project (ui 22).
    static func one(_ name: String) -> String { L("Deploy \(name) …", "\(name) deployen …") }
    /// The line of the "deploy all" question that names the first deploys apart (ui 20); nil when there are none.
    static func neverLine(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let list = PhoneProject.nameList(names)
        return names.count == 1 ? L("First deploy ever: \(list).", "Erster Deploy überhaupt: \(list).")
                                : L("First deploy ever for \(names.count): \(list).", "Erster Deploy überhaupt für \(names.count): \(list).")
    }
}

extension Snooze {
    /// When the next hidden project comes back: the list reads the set again then (ui 64).
    static func nextEnd(_ active: [String: Date], now: Date = Date()) -> Date? { active.values.filter { $0 > now }.min() }
}

extension Pins {
    /// A move inside the pins the list shows (`shown`, in pin order); pins the filter hides keep their places (ui 38).
    static func move(shown: [String], from offsets: IndexSet, to destination: Int, _ d: UserDefaults = .standard) {
        var moved = shown
        let picked = offsets.filter { $0 < moved.count }.map { moved[$0] }
        let before = offsets.filter { $0 < min(destination, moved.count) }.count
        moved = moved.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        moved.insert(contentsOf: picked, at: max(0, min(destination - before, moved.count)))
        let set = Set(shown)
        var next = moved.makeIterator()
        d.set(ordered(d).map { set.contains($0) ? (next.next() ?? $0) : $0 }, forKey: defaultsKey)
    }
    /// The pinned projects of `all` in the person's own order.
    static func inOrder(_ all: [PhoneProject], _ d: UserDefaults = .standard) -> [PhoneProject] {
        let order = ordered(d)
        let by = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { by[$0] }
    }
}

extension SameChanges {
    /// "Same changes as …" for every section as shown, merged: the key of a repeat and the key of the row it repeats (ui 103, 104, 227).
    static func firstOf(sections: [[PhoneProject]]) -> [String: String] {
        sections.reduce(into: [String: String]()) { all, rows in all.merge(firstOf(rows)) { a, _ in a } }
    }
}

/// The auto-deploy hint can be put away until the number changes (ui 26).
enum AutoHint {
    static let defaultsKey = "autoHintDismissedCount"
    static func shows(count: Int, dismissed: Int) -> Bool { count > 0 && count != dismissed }
}

/// Long repository groups are cut like the "Up to date" section (ui 51): the number of rows to show, nil for all.
enum LongGroup {
    static let above = 15, to = 10
    static func cut(_ count: Int, open: Bool, searching: Bool) -> Int? { count > above && !open && !searching ? to : nil }
}

// MARK: ui 124–168: row menu, iPad, placeholder rows, empty state

extension NameMask {
    /// A repository's stand-in: "Repository K7Q", so a group header is not taken for a project row (ui 132).
    static func repoAlias(_ repo: String) -> String {
        let code = alias(repo).split(separator: " ").last.map(String.init) ?? ""
        return L("Repository ", "Repository ") + code
    }
}

enum ListPick {
    /// The project an iPad opens beside the list at the start: the first failed one, else the first waiting one (ui 131).
    static func first(_ shown: [PhoneProject]) -> String? {
        (shown.first(where: \.failed) ?? shown.first { $0.group == .waiting })?.key
    }
    /// "Deploy Center – 3 waiting": the window's name in the app switcher and Stage Manager (ui 135).
    static func windowTitle(waiting: Int, failed: Int) -> String {
        if failed > 0 { return L("Deploy Center – \(failed) failed", "Deploy Center – \(failed) fehlgeschlagen") }
        if waiting > 0 { return L("Deploy Center – \(waiting) waiting", "Deploy Center – \(waiting) warten") }
        return "Deploy Center"
    }
    /// The first seven letters of a commit, for a chat (ui 129).
    static func shortSha(_ sha: String) -> String { String(sha.prefix(7)) }
    /// Placeholder rows that fill the height the list has (ui 139): at least three, at most twenty.
    static func placeholderRows(height: Double, density: RowDensity) -> Int {
        let row = density == .comfortable ? 64.0 : 46.0
        return max(3, min(20, Int(height / row)))
    }
}

/// What the empty state says and offers (ui 158, 163–166).
enum EmptyHint {
    /// A refused key (401 or 403) is the likely cause: "Check keys" comes first then.
    static func keyProblem(_ errors: [String], refused: Bool) -> Bool {
        refused || errors.contains { $0.range(of: #"\b(401|403)\b"#, options: .regularExpression) != nil }
    }
    /// "Checked: Vercel (team acme-labs), Render"; nil without any key. The team is a stand-in while names are hidden.
    static func checked(vercel: Bool, team: String?, render: Bool, masked: Bool) -> String? {
        var hosts: [String] = []
        if vercel {
            if let t = team, !t.isEmpty { hosts.append("Vercel (" + L("team ", "Team ") + (masked ? NameMask.alias(t) : t) + ")") } else { hosts.append("Vercel") }
        }
        if render { hosts.append("Render") }
        return hosts.isEmpty ? nil : L("Checked: ", "Geprüft: ") + hosts.joined(separator: ", ")
    }
}

// MARK: ui 170–205: the numbers above the list

/// The four numbers above the list, without the projects hidden on this iPhone (ui 187).
struct SummaryCounts: Equatable {
    var prs = 0, waiting = 0, building = 0, failed = 0, total = 0
    init(_ all: [PhoneProject], hidden: Set<String> = []) {
        let shown = all.filter { !hidden.contains($0.key) }
        prs = shown.waitingPRCount
        waiting = shown.waitingOnly.count
        building = shown.filter(\.building).count
        failed = shown.filter(\.failed).count
        total = all.count
    }
    /// Nothing waits, builds or failed: one good line instead of four zeros (ui 188).
    var allGood: String? {
        guard total > 0, prs == 0, waiting == 0, building == 0, failed == 0 else { return nil }
        return total == 1 ? L("Your project is up to date", "Dein Projekt ist aktuell") : L("All \(total) projects up to date", "Alle \(total) Projekte aktuell")
    }
}

/// What VoiceOver says for a number: "none building" rather than "0 building" (ui 192).
enum SummaryWords {
    enum Kind { case prs, waiting, building, failed }
    static func said(_ n: Int, _ kind: Kind) -> String {
        switch kind {
        case .prs: return n == 0 ? L("no PRs waiting", "keine PRs warten") : n == 1 ? L("1 PR waiting", "1 PR wartet") : L("\(n) PRs waiting", "\(n) PRs warten")
        case .waiting: return n == 0 ? L("no project waiting", "kein Projekt wartet") : n == 1 ? L("1 project waiting", "1 Projekt wartet") : L("\(n) projects waiting", "\(n) Projekte warten")
        case .building: return n == 0 ? L("none building", "keins baut") : n == 1 ? L("1 building", "1 baut") : L("\(n) building", "\(n) bauen")
        case .failed: return n == 0 ? L("no failures", "keine Fehler") : n == 1 ? L("1 failed", "1 Fehler") : L("\(n) failed", "\(n) Fehler")
        }
    }
}

/// A number in the app's language: "1.204" in German, "12K" from ten thousand on, so the row holds (ui 195, 196).
enum StatNumber {
    static func text(_ n: Int) -> String {
        n >= 10_000 ? n.formatted(.number.notation(.compactName).locale(appLocale)) : n.formatted(.number.locale(appLocale))
    }
}
