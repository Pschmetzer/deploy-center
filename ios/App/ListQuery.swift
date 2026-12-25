// Deploy Center for iPhone — the search syntax of the list (`is:failed platform:render repo:x`), as on the Mac.
// No UI here: ios/Tests compiles this file.

import Foundation

/// A search text split into words and `key:value` terms. Unknown keys stay plain words, so "http:" or a name with a
/// colon is still found. A leading "-" turns a term around (`-platform:render`); "…" keeps words together.
struct ListSearch: Equatable {
    var words: [String] = []
    var states: [String] = []        // is:failed, is:waiting, is:building, is:live, is:pinned, is:changed
    var platforms: [String] = []     // platform:vercel, platform:render
    var repos: [String] = []         // repo:name (part of the repository)
    var notStates: [String] = []     // -is:failed
    var notPlatforms: [String] = []  // -platform:render
    var notRepos: [String] = []      // -repo:name
    var owners: [String] = []        // owner:team-web (ideas 74 B108); owner:me is `mine`
    var notOwners: [String] = []     // -owner:team-web
    var mine = false                 // owner:me / owner:ich: the owner is this login or one of its teams (B109)
    var centers: [String] = []       // center:marketing / kostenstelle:marketing, the cost center (IDEEN-74 M 946)
    var notCenters: [String] = []    // -center:marketing
    var clients: [String] = []       // client:nord / kunde:nord, the client (Tenants.swift, IDEEN-74 R 1134)
    var notClients: [String] = []    // -client:nord
    /// Terms with a known key and an unknown value (`is:faild`): they stay words too, so the empty state can name them.
    var unknownTerms: [String] = []

    static let stateWords = ["failed", "waiting", "building", "live", "changed", "pinned", "risky", "migration", "stale",
                             "auto", "paused", "never", "pr", "unknown", "vulnerable", "domain"] + Approvals.filterWords
    static let platformWords = ["vercel", "render"]
    /// German keys and values, mapped to the English terms ("ist:fehler" is "is:failed").
    static let germanKeys = ["ist:": "is:", "plattform:": "platform:"]
    static let germanStates = ["fehler": "failed", "fehlgeschlagen": "failed", "wartet": "waiting", "baut": "building",
                               "aktuell": "live", "angeheftet": "pinned", "geändert": "changed", "heikel": "risky", "pausiert": "paused",
                               "freigegeben": "approved", "verwundbar": "vulnerable", "braucht-freigabe": "needs-approval"]

    /// Splits at any white space (also a non-breaking space or a line break from a chat); "…" or “…” keep a group.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        for ch in text {
            if ch == "\"" || ch == "“" || ch == "”" || ch == "„" {
                quoted.toggle()
                if !quoted && !cur.isEmpty { out.append(cur); cur = "" }
            } else if ch.isWhitespace && !quoted {
                if !cur.isEmpty { out.append(cur); cur = "" }
            } else { cur.append(ch) }
        }
        if !cur.isEmpty { out.append(quoted ? cur.trimmingCharacters(in: .whitespaces) : cur) }
        return out.filter { !$0.isEmpty }
    }

    init(_ text: String) {
        for raw in Self.tokens(text) {
            let negated = raw.count > 1 && raw.hasPrefix("-") && raw.dropFirst().contains(":")
            var t = negated ? String(raw.dropFirst()) : raw
            for (de, en) in Self.germanKeys where t.lowercased().hasPrefix(de) { t = en + t.dropFirst(de.count) }
            let low = t.lowercased()
            if let v0 = Self.value(low, "is:") {
                let v = Self.germanStates[v0] ?? v0
                if Self.stateWords.contains(v) { if negated { notStates.append(v) } else { states.append(v) }; continue }
                if v.isEmpty { continue }    // "is:" while typing
                unknownTerms.append(raw)
            } else if let v = Self.value(low, "platform:") {
                if Self.platformWords.contains(v) { if negated { notPlatforms.append(v) } else { platforms.append(v) }; continue }
                if v.isEmpty { continue }
                unknownTerms.append(raw)
            } else if let v = Self.value(t, "owner:") ?? Self.value(t, "besitzer:") {
                if v.isEmpty { continue }
                if !negated && ["me", "ich", "mine", "meine"].contains(v.lowercased()) { mine = true; continue }
                if negated { notOwners.append(v) } else { owners.append(v) }
                continue
            } else if let v = Self.value(t, "center:") ?? Self.value(t, "kostenstelle:") {
                if v.isEmpty { continue }
                if negated { notCenters.append(v) } else { centers.append(v) }
                continue
            } else if let v = Self.value(t, "client:") ?? Self.value(t, "kunde:") {
                if v.isEmpty { continue }
                if negated { notClients.append(v) } else { clients.append(v) }
                continue
            } else if let v = Self.value(t, "repo:") {
                if v.isEmpty { continue }    // "repo:" while typing: the list stays as it is
                if negated { notRepos.append(v) } else { repos.append(v) }
                continue
            }
            words.append(raw)
        }
    }
    private static func value(_ s: String, _ prefix: String) -> String? {
        s.lowercased().hasPrefix(prefix) ? String(s.dropFirst(prefix.count)) : nil
    }

    /// Whether the search needs the security alerts.
    var needsAlerts: Bool { states.contains("vulnerable") || notStates.contains("vulnerable") }

    var isEmpty: Bool {
        words.isEmpty && states.isEmpty && platforms.isEmpty && repos.isEmpty && notStates.isEmpty && notPlatforms.isEmpty && notRepos.isEmpty
            && owners.isEmpty && notOwners.isEmpty && !mine && centers.isEmpty && notCenters.isEmpty
            && clients.isEmpty && notClients.isEmpty
    }
    /// The words that remain for the plain text search.
    var text: String { words.joined(separator: " ") }

    /// Whether the project has the state of an `is:` term. <approval>: where its approvals stand (Approvals.Status), nil
    /// when not known: is:approved and is:needs-approval then match nothing. <alerts>: the repository's open security
    /// alerts, nil when not read.
    static func has(_ s: String, _ p: PhoneProject, pinned: Bool, approval: Approvals.Status? = nil, alerts: SupplyChain.Alerts? = nil) -> Bool {
        switch s {
        case "vulnerable": return SupplyChain.matchesVulnerable(alerts)
        case "approved", "needs-approval": return Approvals.matches(s, approval)
        case "failed": return p.failed
        case "building": return p.building
        case "waiting": return p.waits
        case "live": return p.group == .live
        case "changed": return p.changed
        case "pinned": return pinned
        case "stale": return PendingAge.level(p.oldestPendingAt) == .stale && p.changed
        case "risky": return !DeployWarnings.riskKinds(p.pendingTitles ?? []).isEmpty
        case "migration": return DeployWarnings.riskKinds(p.pendingTitles ?? []).contains(.migration)
        case "auto": return p.autoDeploy
        case "paused": return p.paused
        case "never": return p.neverDeployed
        case "pr": return (p.pendingPRs ?? 0) > 0
        case "unknown": return p.unknown
        // Every row is production; with a domain it is one people can visit.
        case "domain": return p.domain != nil
        default: return true
        }
    }

    /// <owner>: the project's owner (Owners.swift, from the Mac); <me>: this login and its teams, for owner:me.
    /// <approval>: where the project's approvals stand (Approvals.Status), nil when not known.
    /// <center>: the project's cost center (CostLogic.center, from the Mac's cost-centers.json), nil when it has none.
    func matches(_ p: PhoneProject, pinned: Bool, masked: Bool = NameMask.on, owner: String? = nil, me: Set<String> = [], approval: Approvals.Status? = nil,
                 center: String? = nil, client: String? = nil, alerts: SupplyChain.Alerts? = nil) -> Bool {
        if !clients.isEmpty && !clients.contains(where: { Tenants.matches(client, $0) }) { return false }
        if notClients.contains(where: { Tenants.matches(client, $0) }) { return false }
        let c = center?.lowercased()
        if !centers.isEmpty && !centers.contains(where: { $0.lowercased() == c }) { return false }
        if let c, notCenters.contains(where: { $0.lowercased() == c }) { return false }
        let o = owner?.lowercased()
        if !owners.isEmpty && !owners.contains(where: { $0.lowercased() == o }) { return false }
        if let o, notOwners.contains(where: { $0.lowercased() == o }) { return false }
        if mine && !(o.map { me.map { $0.lowercased() }.contains($0) } ?? false) { return false }
        if !states.allSatisfy({ Self.has($0, p, pinned: pinned, approval: approval, alerts: alerts) }) { return false }
        if notStates.contains(where: { Self.has($0, p, pinned: pinned, approval: approval, alerts: alerts) }) { return false }
        // -is:vulnerable is no all-clear for a repository whose alerts were not read.
        if alerts == nil && notStates.contains("vulnerable") { return false }
        // Several platforms mean "either".
        let platform = p.provider.rawValue.lowercased()
        if !platforms.isEmpty && !platforms.contains(platform) { return false }
        if notPlatforms.contains(platform) { return false }
        // "Hide names" keeps repositories hidden too.
        if !repos.isEmpty {
            guard !masked, let r = p.repo else { return false }
            if !repos.allSatisfy({ r.localizedCaseInsensitiveContains($0) }) { return false }
        }
        // A hidden repository does not exclude: what the screen does not show does not decide either.
        if !masked, let r = p.repo, notRepos.contains(where: { r.localizedCaseInsensitiveContains($0) }) { return false }
        return words.allSatisfy { p.matches($0, masked: masked) }
    }

    /// Terms this iPhone has no data for, so it does not suggest them: the owners are in the Mac's owners.json,
    /// and only missing approvals are seen here, never "approved".
    static let unanswerable = ["owner:", "owner:me", "is:approved"]
    var missingData: String? {
        if mine || !owners.isEmpty {
            return L("This iPhone has no owners: they are in owners.json on the Mac.", "Dieses iPhone kennt keine Besitzer: Sie stehen in der owners.json am Mac.")
        }
        if states.contains("approved") {
            return L("This iPhone only sees missing approvals, not given ones.", "Dieses iPhone sieht nur fehlende Freigaben, keine erteilten.")
        }
        return nil
    }

    /// Suggestions while typing: the last word, completed to a term; terms already in the text are left out.
    /// After "repo:" the names of `repos` follow (none while names are hidden).
    static func suggestions(for text: String, repos: [String] = [], masked: Bool = NameMask.on) -> [String] {
        let parts = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        // After a space the next term starts: every term not yet in the text.
        guard !text.isEmpty, let last = parts.last else { return [] }
        let low = last.lowercased()
        let used = Set(parts.dropLast().map { $0.lowercased() })
        var all = stateWords.map { "is:" + $0 } + platformWords.map { "platform:" + $0 } + ["repo:", "owner:", "owner:me", "center:", "client:"]
        if low.hasPrefix("repo:") && !masked {
            var seen = Set<String>()
            all = repos.filter { seen.insert($0.lowercased()).inserted }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { "repo:" + $0 }
            let v = String(low.dropFirst(5))
            return all.filter { $0.lowercased() != low && (v.isEmpty || $0.dropFirst(5).lowercased().contains(v)) && !used.contains($0.lowercased()) }
        }
        return all.filter { $0.hasPrefix(low) && $0 != low && !used.contains($0) }
    }
    /// The text with its last word replaced by a suggestion.
    static func completing(_ text: String, with suggestion: String) -> String {
        var parts = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if parts.isEmpty { return suggestion }
        parts[parts.count - 1] = suggestion
        return parts.joined(separator: " ") + (suggestion.hasSuffix(":") ? "" : " ")
    }

    /// What a term finds, in words, for the suggestions and VoiceOver; nil for anything else.
    static func explain(_ term: String) -> String? {
        let low = term.lowercased()
        if low == "repo:" { return L("part of the repository name", "Teil des Repository-Namens") }
        if low == "center:" { return L("cost center", "Kostenstelle") }
        if low == "client:" { return L("client", "Kunde") }
        if low.hasPrefix("repo:") { return L("repository ", "Repository ") + term.dropFirst(5) }
        if let v = value(low, "platform:") {
            switch v { case "vercel": return L("Vercel projects", "Vercel-Projekte"); case "render": return L("Render services", "Render-Dienste"); default: return nil }
        }
        guard let v = value(low, "is:") else { return nil }
        switch v {
        case "failed": return L("failed builds", "fehlgeschlagene Builds")
        case "waiting": return L("changes waiting", "wartende Änderungen")
        case "building": return L("building now", "baut gerade")
        case "live": return L("up to date", "aktuell")
        case "changed": return L("new commits", "neue Commits")
        case "pinned": return L("pinned", "angeheftet")
        case "risky": return L("risky commit titles", "heikle Commit-Titel")
        case "migration": return L("a database migration in a commit title", "eine Datenbank-Migration im Commit-Titel")
        case "stale": return L("waiting over 7 days", "wartet über 7 Tage")
        case "auto": return L("auto-deploy on", "Auto-Deploy an")
        case "paused": return L("paused services", "pausierte Dienste")
        case "never": return L("never deployed", "noch nie deployt")
        case "pr": return L("pull requests waiting", "wartende Pull Requests")
        case "unknown": return L("state unknown", "Stand unbekannt")
        case "vulnerable": return L("critical or high security alerts", "kritische oder hohe Sicherheitswarnungen")
        case "approved": return L("approved, ready to deploy", "freigegeben, bereit zum Deploy")
        case "needs-approval": return L("waiting for approval", "wartet auf Freigabe")
        case "domain": return L("production with a domain", "Produktion mit Domain")
        default: return nil
        }
    }
}

/// The line above the list: what needs a look, in one sentence, the most urgent first.
enum ListHeadline {
    /// The Mac's count of today's deploys, only while its feed is fresh and its day is this iPhone's day.
    static func today(_ f: PhoneFeed?, now: Date = Date(), timeZone: TimeZone = .current) -> (total: Int, failed: Int)? {
        guard let f, f.fresh(now: now), let t = f.today(at: now, timeZone: timeZone), t.total > 0 else { return nil }
        return t
    }
    /// "324 deploys today (262 failed)".
    static func todayText(_ t: (total: Int, failed: Int)) -> String {
        (t.total == 1 ? L("1 deploy today", "1 Deploy heute") : L("\(t.total) deploys today", "\(t.total) Deploys heute"))
            + (t.failed > 0 ? L(" (\(t.failed) failed)", " (\(t.failed) fehlgeschlagen)") : "")
    }

    static func line(_ all: [PhoneProject], today: (total: Int, failed: Int)? = nil, stale: Set<ProviderKind> = []) -> String {
        let waiting = all.waitingOnly.count
        let failed = all.filter(\.failed).count
        let building = all.filter(\.building).count
        var parts: [String] = []
        if failed > 0 { parts.append(failed == 1 ? L("1 failed", "1 Fehler") : L("\(failed) failed", "\(failed) Fehler")) }
        if waiting > 0 { parts.append(L("\(waiting) waiting", "\(waiting) warten")) }
        if building > 0 { parts.append(L("\(building) building", "\(building) bauen")) }
        let did = today.map(todayText)
        if !parts.isEmpty { return (parts + [did].compactMap { $0 }).joined(separator: " · ") }
        // No projects (yet): the first load runs under the skeleton, so "all is well" would be a false all-clear.
        if all.isEmpty { return L("No projects yet.", "Noch keine Projekte.") }
        if let note = all.unreadNote(stale) { return did.map { note + " " + $0 + "." } ?? note }
        let calm = all.count == 1 ? L("Your project is up to date.", "Dein Projekt ist aktuell.")
                                  : L("All \(all.count) projects are up to date.", "Alle \(all.count) Projekte sind aktuell.")
        return did.map { calm + " " + $0 + "." } ?? calm
    }
}

extension PhoneProject {
    /// A Vercel project without a Git source: this app cannot deploy it (it deploys the newest commit of a branch).
    var noGitSource: Bool { provider == .vercel && (repo == nil || branch == nil) }
}

/// "Same changes as above": waiting projects of one repository that wait for the same commits say so once.
enum SameChanges {
    /// The keys of projects whose waiting commits equal those of an earlier project of the same repository in `rows`.
    static func repeated(_ rows: [PhoneProject]) -> Set<String> { Set(firstOf(rows).keys) }
    /// Each repeat with the key of the first project it repeats ("Same changes as shop-web").
    static func firstOf(_ rows: [PhoneProject]) -> [String: String] {
        var seen: [String: (titles: [String], key: String)] = [:], out: [String: String] = [:]
        for p in rows {
            guard let repo = p.repo, let titles = p.pendingTitles, !titles.isEmpty, p.changed else { continue }
            if let s = seen[repo] { if s.titles == titles { out[p.key] = s.key } } else { seen[repo] = (titles, p.key) }
        }
        return out
    }
    /// The same per section, each in the order it is shown: the hint lands on the lower row after any sort.
    static func repeated(sections: [[PhoneProject]], sort: ListSort) -> Set<String> {
        sections.reduce(into: Set<String>()) { $0.formUnion(repeated(sort.sorted($1))) }
    }
}

/// How much the list rows say.
enum RowDensity: String, CaseIterable {
    case comfortable, compact
    static let defaultsKey = "rowDensity"
    var title: String { self == .compact ? L("Compact", "Kompakt") : L("Detailed", "Ausführlich") }
    /// The second line in the menu: what the choice shows.
    var subtitle: String { self == .compact ? L("Name and state only", "Nur Name und Stand") : L("Avatar, domain, age", "Avatar, Domain, Alter") }
}
