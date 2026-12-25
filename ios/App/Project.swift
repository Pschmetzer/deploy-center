// Deploy Center for iPhone — One project or service, and the rule for "waiting".

import Foundation

enum ProviderKind: String, Codable, CaseIterable { case vercel = "Vercel", render = "Render" }

/// `deploycenter://select?project=…` as the Mac app, Alfred and Raycast write it: a name, or `platform:name`
/// (the platform in any case), with the platform optionally in a parameter of its own.
enum DeepLink {
    static func target(project: String, platform: String?) -> (name: String, platform: String?) {
        if let i = project.firstIndex(of: ":") {
            let p = String(project[..<i]), n = String(project[project.index(after: i)...])
            if !n.isEmpty && ProviderKind.allCases.contains(where: { $0.rawValue.lowercased() == p.lowercased() }) { return (n, p) }
        }
        return (project, platform)
    }
    /// No platform asked, or the same one, whatever its case.
    /// Names in links are typed by people: "Shop-Web" from a note is "shop-web".
    static func sameName(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
    static func samePlatform(_ raw: String, _ asked: String?) -> Bool { asked.map { raw.lowercased() == $0.lowercased() } ?? true }
    /// A link that arrived before the list was read waits this long for it; later it is dropped.
    static let patience: TimeInterval = 60
}

/// A flag of a saved list or history that an older app did not write yet reads as false. Without this, the synthesized
/// decoder throws `keyNotFound` and one new field after an update drops everything saved.
@propertyWrapper struct DefaultFalse: Codable, Equatable, Sendable {
    var wrappedValue = false
    init(wrappedValue: Bool = false) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = try decoder.singleValueContainer().decode(Bool.self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    func decode(_ type: DefaultFalse.Type, forKey key: Key) throws -> DefaultFalse {
        try decodeIfPresent(type, forKey: key) ?? DefaultFalse()
    }
}

struct PhoneProject: Identifiable, Equatable, Codable {
    let provider: ProviderKind
    let id: String
    let name: String
    var repo: String? = nil
    var repoId: Int? = nil
    /// The folder of a monorepo the project builds from (Vercel's rootDirectory, Render's rootDir); nil: the repo root.
    var rootDir: String? = nil
    var branch: String? = nil
    var domain: String? = nil
    var moreDomains: [String]? = nil   // further own domains, when the provider names several; Optional for stored lists
    @DefaultFalse var autoDeploy = false
    @DefaultFalse var paused = false
    @DefaultFalse var deployable = false
    var liveId: String? = nil
    var liveSha: String? = nil
    var liveMsg: String? = nil
    var liveAt: Date? = nil
    var liveState: String? = nil
    var latestState: String? = nil
    var latestId: String? = nil
    var latestAt: Date? = nil          // when the newest attempt started
    var headSha: String? = nil
    var headAt: Date? = nil
    var headMsg: String? = nil
    var pendingCommits: Int? = nil
    var pendingPRs: Int? = nil
    var oldestPendingAt: Date? = nil
    var compareStatus: String? = nil
    @DefaultFalse var rewritten = false
    var openPRs: Int? = nil
    var fetchError: String? = nil
    /// GitHub refused its token on the last read: the detail page offers to set it.
    var githubKeyRejected: Bool? = nil
    var kind: String? = nil            // Render's service type ("web_service", "static_site", …)
    /// Titles of the commits that wait (oldest first), at most 20: what goes live with the next deploy.
    var pendingTitles: [String]? = nil
    var pendingInfo: PendingInfo? = nil
    /// GitHub lists at most 100 open PRs per page and 250 commits per compare: the counts are then "at least".
    @DefaultFalse var openPRsCapped = false
    @DefaultFalse var pendingCapped = false
    /// Some waiting commits could not be matched to a PR (too many, or a failed lookup): the PR count is a minimum.
    @DefaultFalse var pendingPRsAtLeast = false
    var prsAtLeast: Bool { pendingCapped || pendingPRsAtLeast }
    /// The repo is on a host this app does not read (GitLab, Bitbucket): no "waiting" for it.
    var otherHost: String? = nil
    /// A repo outside GitHub (GitLab, Bitbucket): deployable, but only GitHub is compared.
    var foreignRepo: Bool { otherHost != nil }
    /// Render: the workspace (owner) id, for reading build logs and renderOwnerIds. Vercel: the team it was read from.
    var owner: String? = nil

    var key: String { provider.rawValue + "/" + id }

    /// Vercel: the project's page, taken from a deploy's inspector address (the list does not carry the team's slug).
    var vercelDashboard: String? = nil

    /// The project's page at its provider; nil when it is not known.
    var dashboardURL: URL? {
        if provider == .vercel { return vercelDashboard.flatMap { URL(string: $0) } }
        let section = ["static_site": "static", "cron_job": "cron", "background_worker": "worker"][kind ?? ""] ?? "web"
        return URL(string: "https://dashboard.render.com/\(section)/\(id)")
    }

    static var buildingStates: Set<String> { DeployRule.buildingStates }
    static var failedStates: Set<String> { DeployRule.failedStates }

    /// The rule itself lives in shared/DeployRule.swift (the port of `deploys changed`'s CHANGED_RULE).
    var building: Bool { DeployRule.building(live: liveState, latest: latestState) }
    var failed: Bool { DeployRule.failed(latest: latestState, building: building) }
    /// The newest attempt was canceled: neither building nor failed, but worth saying.
    var canceled: Bool { !building && ["canceled", "cancelled"].contains(latestState?.lowercased() ?? "") }
    /// There is something newer than what is live.
    var changed: Bool {
        DeployRule.changed(deployable: deployable, paused: paused, building: building, readError: fetchError != nil,
                           compareStatus: compareStatus, liveSha: liveSha, headSha: headSha, liveAt: liveAt, headAt: headAt)
    }
    /// Commits exist, but nothing was ever deployed to production: the first deploy waits.
    var neverDeployed: Bool {
        DeployRule.neverDeployed(deployable: deployable, paused: paused, building: building, readError: fetchError != nil,
                                 liveSha: liveSha, liveAt: liveAt, liveState: liveState, headSha: headSha, headAt: headAt)
    }
    /// "https://vercel.com/team/project/abc123" (a deploy's inspector page) → the project's page; anything else → nil.
    static func vercelProjectPage(inspector: String?) -> String? {
        guard let s = inspector, let u = URL(string: s), u.scheme == "https", u.host == "vercel.com", u.pathComponents.count == 4 else { return nil }
        return u.deletingLastPathComponent().absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    /// Where the real Vercel costs are: the team's usage page when all projects share one team, else the own dashboard.
    static func vercelCosts(_ projects: [PhoneProject]) -> URL? {
        let teams = Set(projects.compactMap { $0.vercelDashboard.flatMap { URL(string: $0)?.pathComponents.dropFirst().first } })
        return URL(string: teams.count == 1 ? "https://vercel.com/\(teams.first!)/~/usage" : "https://vercel.com/dashboard")
    }
    /// "Deploy" would build what is already live: nothing new, failed or unknown.
    var upToDate: Bool { !changed && !neverDeployed && !failed && !building && !unknown && liveSha != nil && liveSha == headSha }
    var unknown: Bool { deployable && !paused && !foreignRepo && (fetchError != nil || (headSha == nil && headAt == nil)) }

    /// A provider state ("BUILDING", "build_failed", …) in words.
    static func stateWord(_ raw: String) -> String {
        switch raw.lowercased() {
        case "queued", "created", "initializing": L("queued", "in der Warteschlange")
        case "building", "build_in_progress": L("building", "baut")
        case "update_in_progress", "pre_deploy_in_progress", "deploying": L("going live", "geht live")
        case "ready", "live", "succeeded": L("live", "live")
        case "error", "build_failed": L("build failed", "Build fehlgeschlagen")
        case "blocked": L("blocked by Vercel", "von Vercel blockiert")
        case "update_failed": L("update failed", "Update fehlgeschlagen")
        case "pre_deploy_failed": L("pre-deploy failed", "Pre-Deploy fehlgeschlagen")
        case "canceled", "cancelled": L("canceled", "abgebrochen")
        case "deactivated": L("replaced", "abgelöst")
        case "starting": L("starting", "startet")
        // A Render pause, resume, restart or auto-deploy switch: no deploy.
        case "service": L("changing the service", "Dienst wird geändert")
        case "rollback", "rolling back": L("rolling back", "rollt zurück")
        default: raw.lowercased().replacingOccurrences(of: "_", with: " ")
        }
    }

    /// What the row and the status line say while this app works on the project: a deploy names itself,
    /// a rollback and a service action must not read as one.
    static func runningText(_ state: String) -> String {
        ["rollback", "service"].contains(state) ? stateWord(state) : L("deploying: ", "deployt: ") + stateWord(state)
    }

    /// Why "Deploy" is off, in one sentence; nil when it can start. The order is the order of what to do first.
    func deployBlocked(running: Bool, offline: Bool) -> String? {
        if offline { return L("You are offline.", "Du bist offline.") }
        if running { return L("Deploy Center is already working on this project.", "Deploy Center arbeitet schon an diesem Projekt.") }
        if building { return L("A build is running.", "Ein Build läuft.") }
        if deployable { return nil }
        if paused { return L("The service is paused: resume it first.", "Der Dienst ist pausiert: erst fortsetzen.") }
        if kind == "cron_job" { return L("A cron job runs the newest commit at its next schedule.", "Ein Cron-Job läuft mit dem neuesten Commit zum nächsten Termin.") }
        if let h = otherHost { return L("The repository is on \(h): deploy it there.", "Das Repository liegt auf \(h): dort deployen.") }
        return L("No Git repository and branch are known for it.", "Dafür sind weder Git-Repository noch Branch bekannt.")
    }

    /// The search of the list: what is on screen. With "Hide names" the stand-in is found and the hidden
    /// name, repository, domain, commit titles and commits are not.
    func matches(_ query: String, masked: Bool = NameMask.on) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        var texts = [NameMask.alias(key), provider.rawValue]
        if !masked {
            texts = [name, repo ?? "", domain ?? "", provider.rawValue, headMsg ?? "", liveMsg ?? ""] + (pendingTitles ?? [])
            // A commit by its start, from the 7 characters git shows.
            if q.count >= 7 && [headSha, liveSha].contains(where: { $0?.lowercased().hasPrefix(q.lowercased()) == true }) { return true }
        }
        return texts.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    enum Group: Int, CaseIterable { case attention, waiting, live
        var title: String {
            switch self {
            case .attention: L("Needs attention", "Braucht Aufmerksamkeit")
            case .waiting: L("Waiting", "Wartet")
            case .live: L("Up to date", "Aktuell")
            }
        }
    }
    var group: Group { building || failed ? .attention : (waits ? .waiting : .live) }
    /// Waits to go live: something newer than what is live, or a first deploy. A failed attempt does not take that
    /// away (the Mac and `deploys changed` count such a project too); the list still shows it under "Needs attention".
    var waits: Bool { changed || neverDeployed }

    var snapshotStatus: DeploySnapshot.Project.Status? {
        building ? .building : failed ? .failed : waits ? .waiting : nil
    }
}

/// The language the app shows: what iOS picked from the bundle's localizations (en, de), so texts,
/// system dialogs and dates agree, also with a per-app language from the iOS Settings.
let appLanguage: String = Bundle.main.preferredLocalizations.first?.hasPrefix("de") == true ? "de" : "en"
/// Dates and relative times in the language of the texts; the region still sets the formats.
let appLocale: Locale = {
    var c = Locale.Components(locale: .current)
    c.languageComponents = .init(identifier: appLanguage)
    return Locale(components: c)
}()

/// Settings → "Hide names": the screen can be shown to others. Every project gets a stable stand-in
/// ("Project K7Q") on every screen, in notifications, Siri answers and widgets; the real names stay on the phone.
enum NameMask {
    /// The switch in Settings, or the company's MDM (hideProjectNames, IDEEN-74 F461, F463, F467): names stay out of the
    /// list, notifications, Spotlight, Handoff and widgets. Read straight from the managed dictionary (ManagedConfig.defaultsKey;
    /// a literal, as tests/ios-rule-tests.sh compiles this file alone): called per row.
    static var on: Bool {
        let d = UserDefaults.standard
        return d.bool(forKey: "maskNames") || (d.dictionary(forKey: "com.apple.configuration.managed")?["hideProjectNames"] as? Bool) == true
    }
    /// The same key always gives the same stand-in (FNV-1a, three base-36 letters), so rows stay apart.
    static func alias(_ key: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let code = String(String(h % 46656, radix: 36).uppercased().reversed()).padding(toLength: 3, withPad: "0", startingAt: 0)
        return L("Project ", "Projekt ") + code
    }
}

extension PhoneProject {
    /// The name to show: the real one, or the stand-in while "Hide names" is on.
    /// Without hidden or direction-changing characters, so two names cannot pass for one (TextSafety, IDEEN-74 F497).
    var shownName: String { NameMask.on ? NameMask.alias(key) : TextSafety.clean(name) }
    /// The domain names the project too: hidden while "Hide names" is on.
    var shownDomain: String? { NameMask.on ? nil : domain }
    var shownMoreDomains: [String] { NameMask.on ? [] : moreDomains ?? [] }
}

func L(_ en: String, _ de: String) -> String { DeploySnapshot.localized(appLanguage, en, de) }
var appIsGerman: Bool { appLanguage == "de" }

/// "1 commit", "3 commits", "100+ PRs": the number with the singular or plural word.
func plural(_ n: Int, _ one: (String, String), _ many: (String, String), atLeast: Bool = false) -> String {
    "\(n)\(atLeast ? "+" : "") " + (n == 1 && !atLeast ? L(one.0, one.1) : L(many.0, many.1))
}

extension PhoneProject {
    /// Repo facts from `filled` (same repo, branch and live commit), deploy facts from `own`.
    static func merging(_ own: PhoneProject, _ filled: PhoneProject) -> PhoneProject {
        var x = own
        x.headSha = filled.headSha; x.headAt = filled.headAt; x.headMsg = filled.headMsg
        x.pendingCommits = filled.pendingCommits; x.pendingPRs = filled.pendingPRs; x.oldestPendingAt = filled.oldestPendingAt
        x.compareStatus = filled.compareStatus; x.rewritten = filled.rewritten; x.openPRs = filled.openPRs
        x.pendingTitles = filled.pendingTitles; x.pendingInfo = filled.pendingInfo; x.openPRsCapped = filled.openPRsCapped; x.pendingCapped = filled.pendingCapped; x.pendingPRsAtLeast = filled.pendingPRsAtLeast
        x.fetchError = own.fetchError ?? filled.fetchError
        x.githubKeyRejected = own.fetchError == nil ? filled.githubKeyRejected : nil
        return x
    }
}

extension PhoneProject {
    /// Names as a person sorts them ("app2" before "app10", umlauts in place, case ignored); the key breaks a tie,
    /// so two projects of one name (two teams) keep their place between loads.
    static func nameOrder(_ a: PhoneProject, _ b: PhoneProject) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return a.key < b.key
        }
    }
    /// "Atlas, Harbor, Nova, Cedar, Quartz and 35 more": at most `limit` names, then the rest as a number.
    static func nameList(_ names: [String], limit: Int = 5) -> String {
        guard names.count > limit else { return names.joined(separator: ", ") }
        let more = names.count - limit
        return names.prefix(limit).joined(separator: ", ") + L(" and \(more) more", " und \(more) weitere")
    }
}

extension Array where Element == PhoneProject {
    /// Why "nothing waits" cannot be said: a host that could not be read (`unread`: PhoneStore.stale), or projects whose
    /// branch could not be read (GitHub's rate limit, a refused token, a private repository). Nil when all of it is known.
    func unreadNote(_ unread: Set<ProviderKind> = []) -> String? {
        if !unread.isEmpty {
            let names = unread.map(\.rawValue).sorted().joined(separator: ", ")
            return L("\(names) could not be read.", "\(names) konnte nicht gelesen werden.")
        }
        let n = filter(\.unknown).count
        return n == 0 ? nil : n == 1 ? L("The state of 1 project is unknown.", "Der Stand von 1 Projekt ist unbekannt.")
            : L("The state of \(n) projects is unknown.", "Der Stand von \(n) Projekten ist unbekannt.")
    }

    /// The projects the app counts as "waiting": one rule for the app, the widgets and Siri.
    var waitingOnly: [PhoneProject] { filter(\.waits) }
    /// PRs that wait. Projects of one repo share commits and PRs: each repo counts once.
    var waitingPRCount: Int { perRepo { $0.pendingPRs ?? 0 } }
    /// Commits that wait, counted like the PRs.
    var waitingCommitCount: Int { perRepo { $0.pendingCommits ?? 0 } }
    private func perRepo(_ value: (PhoneProject) -> Int) -> Int {
        // One repo, one live commit: the same PRs wait for both projects. A project at another live commit
        // of the same repo has its own count (the PRs since that commit differ), so the key holds the commit too.
        var perRepo: [String: Int] = [:]
        for p in waitingOnly {
            let k = p.repo.map { $0 + "@" + (p.liveSha ?? "") } ?? p.key
            perRepo[k] = Swift.max(perRepo[k] ?? 0, value(p))
        }
        return perRepo.values.reduce(0, +)
    }
}


/// A key that was cut up on its way (a line break in the middle from a clipboard or a handoff) only ever
/// gives a 401 later. Checked before it is saved; nil when the shape is fine.
enum TokenShape {
    /// A Vercel team id is `team_…`; a team slug pasted instead gives a 403 only when the list loads.
    static func teamProblem(_ value: String) -> String? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty || v.hasPrefix("team_") { return nil }
        return L("A Vercel team id starts with team_ (Team Settings → General), not the team's name.",
                 "Eine Vercel-Team-ID beginnt mit team_ (Team-Einstellungen → Allgemein), nicht mit dem Namen des Teams.")
    }
    /// Which field a value was typed into: each has its own shape.
    enum Kind { case vercel, team, render, github }

    static func problem(_ value: String, kind: Kind) -> String? {
        if kind == .team { return teamProblem(value) }
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return nil }
        // The Mac's connection code (the QR code's text) pasted here: it holds keys, but goes to "Connect to the Mac".
        if v.contains("deploycenter-link:") {
            return L("This is the Mac's connection code, not a key. Use “Connect to the Mac …” and paste it there.",
                     "Das ist der Verbindungscode vom Mac, kein Schlüssel. Nimm „Mit dem Mac verbinden …“ und füge ihn dort ein.")
        }
        if v.lowercased().hasPrefix("bearer ") {
            return L("Remove “Bearer ” before the key.", "Entferne „Bearer “ vor dem Schlüssel.")
        }
        let quotes: Set<Character> = ["\"", "'", "“", "”", "„", "‚", "‘", "’", "«", "»"]
        if let f = v.first, let l = v.last, quotes.contains(f) || quotes.contains(l) {
            return L("Remove the quotation marks around the key.", "Entferne die Anführungszeichen um den Schlüssel.")
        }
        if v.contains(where: { $0.isWhitespace || $0.isNewline }) {
            return L("The key contains a space or a line break. Paste it again as one piece.",
                     "Der Schlüssel enthält ein Leerzeichen oder einen Zeilenumbruch. Füge ihn noch einmal als ein Stück ein.")
        }
        // The most common copy mistake: a key in the wrong field.
        if kind == .render, v.hasPrefix("ghp_") || v.hasPrefix("github_pat_") {
            return L("That looks like a GitHub token. It belongs in the GitHub field.", "Das sieht nach einem GitHub-Token aus. Es gehört ins GitHub-Feld.")
        }
        if kind != .render, v.hasPrefix("rnd_") {
            return L("That looks like a Render key. It belongs in the Render field.", "Das sieht nach einem Render-Schlüssel aus. Er gehört ins Render-Feld.")
        }
        // Classic, fine-grained and app tokens have a prefix; tokens from before 2021 are 40 hex characters.
        if kind == .github, !["ghp_", "github_pat_", "gho_", "ghu_", "ghs_"].contains(where: v.hasPrefix), !(v.count == 40 && v.allSatisfy(\.isHexDigit)) {
            return L("A GitHub token starts with ghp_, github_pat_ or gho_, or is 40 characters of 0-9 and a-f.",
                     "Ein GitHub-Token beginnt mit ghp_, github_pat_ oder gho_, oder es sind 40 Zeichen aus 0-9 und a-f.")
        }
        if kind == .render, !v.hasPrefix("rnd_") {
            return L("A Render key starts with rnd_. Check that it is the whole key.",
                     "Ein Render-Schlüssel beginnt mit rnd_. Prüfe, ob es der ganze Schlüssel ist.")
        }
        return nil
    }
}

/// Deploys that did not start because the phone was offline: kept by name, said once when the network is back.
enum OfflineMissed {
    /// The names so far plus the new ones, each once, in the order they were asked for.
    static func add(_ have: [String], _ new: [String]) -> [String] {
        var out = have
        for n in new where !out.contains(n) { out.append(n) }
        return out
    }
    /// The hint for the way back online; nil when nothing was missed. Long lists are cut after three names.
    static func note(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(3).joined(separator: ", ")
        let more = names.count > 3 ? L(" and \(names.count - 3) more", " und \(names.count - 3) weitere") : ""
        return L("Back online. Not started while offline: \(shown)\(more). Deploy again if you still want it.",
                 "Wieder online. Nicht gestartet, weil du offline warst: \(shown)\(more). Deploye erneut, wenn du es noch willst.")
    }
}
