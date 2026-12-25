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
    private var unread = false
    init(_ all: [PhoneProject], hidden: Set<String> = [], stale: Set<ProviderKind> = []) {
        let shown = all.filter { !hidden.contains($0.key) }
        prs = shown.waitingPRCount
        waiting = shown.waitingOnly.count
        building = shown.filter(\.building).count
        failed = shown.filter(\.failed).count
        total = all.count
        unread = shown.unreadNote(stale) != nil
    }
    /// How long nothing has failed, from the Mac's count of failures a day (oldest first, today last).
    static func sinceFailure(_ failedPerDay: [Int]?) -> String? {
        guard let days = failedPerDay, !days.isEmpty else { return nil }
        guard let last = days.lastIndex(where: { $0 > 0 }) else {
            return L("No failed deploy in \(days.count) days", "Seit \(days.count) Tagen kein fehlgeschlagener Deploy")
        }
        let ago = days.count - 1 - last
        return ago == 0 ? L("Last failure today", "Letzter Fehler heute")
            : ago == 1 ? L("Last failure yesterday", "Letzter Fehler gestern") : L("Last failure \(ago) days ago", "Letzter Fehler vor \(ago) Tagen")
    }

    /// Nothing waits, builds or failed: one good line instead of four zeros (ui 188).
    var allGood: String? {
        guard total > 0, !unread, prs == 0, waiting == 0, building == 0, failed == 0 else { return nil }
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

// MARK: ui 212–236: the row's words, testable here (ui 218, 219)

/// "5 minutes ago" in the app's language.
func relative(_ d: Date) -> String {
    d.formatted(Date.RelativeFormatStyle(presentation: .named, locale: appLocale))
}

extension PhoneProject {
    /// One line to pass on about this project: name, what waits, since when it is live, and the host.
    var statusLine: String {
        var parts = [stateText]
        if let t = liveAt { parts.append(L("went live ", "live gegangen ") + relative(t)) }
        parts.append(provider.rawValue)
        return shownName + ": " + parts.joined(separator: ", ")
    }

    var stateText: String {
        if building { return L("building", "baut") }
        if failed { return latestState.map(Self.stateWord) ?? L("failed", "fehlgeschlagen") }
        // Before `changed`: after a force push the compare fails and the count is unknown, not 0.
        if rewritten && changed { return L("history rewritten (force push) · count unknown", "Verlauf neu geschrieben (Force-Push) · Anzahl unbekannt") }
        if changed {
            let prs = (pendingPRs ?? 0) > 0 ? plural(pendingPRs!, ("PR", "PR"), ("PRs", "PRs"), atLeast: prsAtLeast) + " · " : ""
            guard let n = pendingCommits else { return prs + L("waiting · count unknown", "wartet · Anzahl unbekannt") }
            return prs + (n == 1 ? L("1 commit waiting", "1 Commit wartet") : L("\(n) commits waiting", "\(n) Commits warten"))
        }
        if neverDeployed { return L("never deployed", "noch nie deployt") }
        if paused { return L("paused", "pausiert") }
        if rewritten { return L("history rewritten (force push)", "Verlauf neu geschrieben (Force-Push)") }
        if let h = otherHost { return L("on \(h) · not checked here", "auf \(h) · hier nicht geprüft") }
        if unknown { return L("state unknown · pull to reload", "Stand unbekannt · zum Neuladen ziehen") }
        if noGitSource { return L("no Git source · can't deploy here", "keine Git-Quelle · hier nicht deploybar") }
        if canceled { return L("up to date · last build canceled", "aktuell · letzter Build abgebrochen") }
        return L("up to date", "aktuell")
    }

    /// What goes live, for the confirmation: warnings first (the dialog may cut the end, ui 215), then the newest commit
    /// in one short line (ui 213), how much waits, what it costs on this host (ui 216) and how the last deploy went (ui 217).
    var deploySummary: String { deploySummary() }
    func deploySummary(now: Date = Date(), _ d: UserDefaults = .standard) -> String {
        let sha = headSha.map { " (\($0.prefix(7)))" } ?? ""
        var s = headMsg.map { RowWords.firstLine($0) }.map { L("\"\($0)\"\(sha) ", "„\($0)“\(sha) ") } ?? ""
        if let n = pendingCommits, n > 0 {
            s += L("and \(plural(n, ("commit", "Commit"), ("commits", "Commits"))) in all", "und insgesamt \(plural(n, ("commit", "Commit"), ("commits", "Commits")))")
            if let k = pendingPRs, k > 0 { s += L(" from \(plural(k, ("PR", "PR"), ("PRs", "PRs"), atLeast: prsAtLeast))", " aus \(plural(k, ("PR", "PR"), ("PRs", "PRs"), atLeast: prsAtLeast))") }
            s += " "
        }
        let branch = branch ?? L("the connected branch", "dem verbundenen Branch")
        let what = s.isEmpty ? L("The newest commit of \(branch) ", "Der neueste Commit von \(branch) ") : s
        let cost = provider == .render ? L("This can use pipeline minutes.", "Das kann Pipeline-Minuten verbrauchen.")
                                       : L("This can cost build minutes.", "Das kann Build-Minuten kosten.")
        var out = what + L("goes live on \(provider.rawValue).", "geht auf \(provider.rawValue) live.") + " " + cost
        if let t = latestAt {
            out += failed ? L(" Last deploy \(relative(t)) (failed).", " Letzter Deploy \(relative(t)) (fehlgeschlagen).")
                          : L(" Last deploy \(relative(t)).", " Letzter Deploy \(relative(t)).")
        }
        if let u = DeployPlan.usualTime(HistoryCache.load(key)) { out += " " + u }
        let hints = RiskHint.hints(titles: pendingTitles ?? [], pending: pendingCommits, info: pendingInfo).map(\.text) + [HistoryInsight.timeHint(now: now)].compactMap { $0 }
        return (DeployWarnings.lines(self, now: now, d) + [out] + hints).joined(separator: "\n")
    }
}

enum RowWords {
    /// What VoiceOver says after a row: that it opens, and what waits in the actions rotor (a swipe the person cannot
    /// see). Empty for a row that does not open.
    static func hint(opens: Bool, deploy: Bool, rollBack: Bool) -> String {
        guard opens else { return "" }
        let more = [deploy ? L("deploy", "Deployen") : nil, rollBack ? L("roll back", "Zurückrollen") : nil].compactMap { $0 }
        let open = L("Opens the project", "Öffnet das Projekt")
        return more.isEmpty ? open : open + L(". In the actions: ", ". In den Aktionen: ") + more.joined(separator: ", ")
    }
    /// Under a failed build the Mac's autofix works on.
    static var autofix: String { L("Autofix is on it", "Autofix arbeitet") }
    /// The first line of a commit message, at most 80 characters (ui 213).
    static func firstLine(_ message: String, limit: Int = 80) -> String {
        let line = message.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return line.count > limit ? String(line.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" : line
    }
    /// The first words of the likely cause of a failed build, from the log saved on this iPhone (ui 212); nil without one.
    static func cause(_ p: PhoneProject, german: Bool = appIsGerman) -> String? {
        guard p.failed, let log = LogCache.load(p.key, deploy: p.latestId),
              let hint = FailureHint.hint(lines: log.lines, errorAt: log.errorAt) else { return nil }
        let sentence = hint.text(german: german).split(separator: ".").first.map(String.init) ?? ""
        return sentence.isEmpty ? nil : firstLine(sentence, limit: 48)
    }
    /// A running build's age as "1:23" or "1:02:03" (ui 236).
    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        let h = s / 3600, m = (s % 3600) / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }
}
