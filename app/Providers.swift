// Deploy Center — Which platforms the window shows, and how its tabs are laid out.
// The list comes from `deploys providers --json`; a script without that command means Vercel and Render.
// Everything here is plain data and pure functions, so the tests can check it without a window.

import Foundation

/// What a provider can do, as `deploys providers --json` says. A missing field counts as "no".
struct ProviderCaps: Decodable, Equatable, Sendable {
    var off = false, sha = false, cancel = false, rollback = false, logs = false, preview = false

    init(off: Bool = false, sha: Bool = false, cancel: Bool = false, rollback: Bool = false, logs: Bool = false, preview: Bool = false) {
        self.off = off; self.sha = sha; self.cancel = cancel; self.rollback = rollback; self.logs = logs; self.preview = preview
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ k: CodingKeys) -> Bool { ((try? c.decodeIfPresent(Bool.self, forKey: k)) ?? nil) ?? false }
        off = flag(.off); sha = flag(.sha); cancel = flag(.cancel); rollback = flag(.rollback); logs = flag(.logs); preview = flag(.preview)
    }
    private enum CodingKeys: String, CodingKey { case off, sha, cancel, rollback, logs, preview }
}

/// One platform as the window knows it: enough for a tab and a switch in Settings.
/// Vercel and Render also have a `Platform`, which loads and deploys; a later provider only needs this.
struct ProviderInfo: Decodable, Identifiable, Equatable, Sendable {
    let id: String          // the script's name: "vercel", "render", …
    let label: String       // what the tab says: "Vercel"
    var enabled: Bool
    var caps: ProviderCaps
    /// The provider's status page as the script reports it (`statusPage`); see `statusURL`.
    var statusPage: String?

    init(id: String, label: String, enabled: Bool, caps: ProviderCaps = ProviderCaps(), statusPage: String? = nil) {
        self.id = id; self.label = label; self.enabled = enabled; self.caps = caps; self.statusPage = statusPage
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id).lowercased()
        self.id = id
        let l = ((try? c.decodeIfPresent(String.self, forKey: .label)) ?? nil) ?? ""
        let fromId = id.prefix(1).uppercased() + String(id.dropFirst())
        label = l.isEmpty ? fromId : l
        enabled = ((try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil) ?? false
        caps = ((try? c.decodeIfPresent(ProviderCaps.self, forKey: .caps)) ?? nil) ?? ProviderCaps()
        let page = ((try? c.decodeIfPresent(String.self, forKey: .statusPage)) ?? nil) ?? ""
        statusPage = page.hasPrefix("https://") ? page : nil
    }
    private enum CodingKeys: String, CodingKey { case id, label, enabled, caps, statusPage }

    /// The status page: the script's (https only), else the one the app knows for this provider.
    var statusURL: URL? { (statusPage ?? Self.knownStatusPages[id]).flatMap(URL.init(string:)) }
    /// The machine-readable status (Atlassian Statuspage, `/api/v2/status.json`); only for the known
    /// pages that have one, so a page of the script is linked but never fetched.
    var statusFeed: URL? { Self.statuspageHosted.contains(id) ? Self.knownStatusPages[id].flatMap { URL(string: $0 + "/api/v2/status.json") } : nil }
    static let knownStatusPages = ["vercel": "https://www.vercel-status.com", "render": "https://status.render.com",
                                   "netlify": "https://www.netlifystatus.com", "cloudflare": "https://www.cloudflarestatus.com",
                                   "digitalocean": "https://status.digitalocean.com", "amplify": "https://health.aws.amazon.com/health/status",
                                   "railway": "https://status.railway.com", "fly": "https://status.flyio.net"]
    private static let statuspageHosted: Set<String> = ["vercel", "render", "netlify", "cloudflare", "digitalocean"]
    /// The source hosts the status banner also watches, next to the platforms.
    static let gitHosts: [(label: String, page: String, feed: String)] = [
        ("GitHub", "https://www.githubstatus.com", "https://www.githubstatus.com/api/v2/status.json")]
    /// Watched only while a project's repo is on gitlab.com (docs/GITLAB.md): nobody else asks GitLab's status page.
    static let gitLabHost: (label: String, page: String, feed: String) =
        ("GitLab", "https://status.gitlab.com", "https://status.gitlab.com/api/v2/status.json")
    /// The git hosts to watch: GitHub always, GitLab when one of the repos is on gitlab.com.
    static func watchedGitHosts(repos: [String?]) -> [(label: String, page: String, feed: String)] {
        gitHosts + (repos.contains { ($0 ?? "").lowercased().hasPrefix("gitlab.com/") } ? [gitLabHost] : [])
    }

    /// The app's own loader for this provider, if it has one.
    var platform: Platform? { Platform.allCases.first { $0.cli == id } }

    /// What an older script (without `deploys providers`) has: Vercel and Render, both on.
    /// The list at launch with the platforms switched off in Settings already off: no tab, no cache read, no refresh
    /// for them before the script's list arrives.
    static func withOff(_ list: [ProviderInfo], off: Set<String>) -> [ProviderInfo] {
        list.map { var p = $0; if off.contains(p.id) { p.enabled = false }; return p }
    }

    static let builtIn: [ProviderInfo] = [
        ProviderInfo(id: "vercel", label: "Vercel", enabled: true,
                     caps: ProviderCaps(off: true, sha: true, cancel: true, rollback: true, logs: true, preview: true)),
        ProviderInfo(id: "render", label: "Render", enabled: true,
                     caps: ProviderCaps(off: true, sha: true, cancel: true, rollback: true, logs: true, preview: false)),
    ]

    /// What a platform is called ("DigitalOcean App Platform", not "Digitalocean"): the script's label
    /// when it reported one, then the providers it ships with, then the id with a capital.
    static func label(for id: String) -> String {
        let key = id.lowercased()
        labelLock.lock(); let seen = seenLabels[key]; labelLock.unlock()
        if let seen { return seen }
        if let k = known[key] { return k }
        return key.prefix(1).uppercased() + String(key.dropFirst())
    }
    static func remember(_ list: [ProviderInfo]) {
        labelLock.lock(); for p in list { seenLabels[p.id] = p.label }; labelLock.unlock()
    }
    private static let known = ["vercel": "Vercel", "render": "Render", "netlify": "Netlify", "cloudflare": "Cloudflare Pages",
                                "coolify": "Coolify", "digitalocean": "DigitalOcean App Platform", "amplify": "AWS Amplify Hosting"]
    private static let labelLock = NSLock()
    nonisolated(unsafe) private static var seenLabels: [String: String] = [:]

    /// Shown in Settings as "coming soon" until the script reports them.
    static let comingSoon: [ProviderInfo] = [
        ProviderInfo(id: "netlify", label: "Netlify", enabled: false),
        ProviderInfo(id: "cloudflare", label: "Cloudflare Pages", enabled: false),
        ProviderInfo(id: "railway", label: "Railway", enabled: false),
        ProviderInfo(id: "fly", label: "Fly.io", enabled: false),
    ]

    /// The answer of `deploys providers --json`, or the built-in two when there is none or it cannot be read.
    /// Returns whether the list came from the script, so Settings knows if switches can work.
    static func parse(_ data: Data?) -> (list: [ProviderInfo], fromScript: Bool) {
        guard let data, let all = try? JSONDecoder().decode([Lossy<ProviderInfo>].self, from: data) else { return (builtIn, false) }
        var seen = Set<String>()
        let list = all.compactMap(\.value).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        return list.isEmpty ? (builtIn, false) : (ordered(list), true)
    }

    /// Vercel and Render first, as the window always had them (⌘1 Vercel, ⌘2 Render); the others
    /// after them in the script's order (it lists them alphabetically).
    static func ordered(_ list: [ProviderInfo]) -> [ProviderInfo] {
        let first = builtIn.map(\.id)
        func rank(_ p: ProviderInfo) -> Int { first.firstIndex(of: p.id) ?? first.count }
        return list.enumerated().sorted { a, b in
            rank(a.element) != rank(b.element) ? rank(a.element) < rank(b.element) : a.offset < b.offset
        }.map(\.element)
    }

    /// The providers the window shows. None switched on would leave an empty window: then the built-in two.
    static func enabled(_ all: [ProviderInfo]) -> [ProviderInfo] {
        let on = all.filter(\.enabled)
        return on.isEmpty ? builtIn : on
    }

    /// One row of Settings → Platforms.
    struct SettingsRow: Identifiable {
        let info: ProviderInfo
        /// Reported by the script (or built in): it can be switched. Otherwise "coming soon".
        let available: Bool
        var id: String { info.id }
    }

    /// The rows of Settings → Platforms: what the script reports, then the ones still to come.
    static func settingsRows(_ reported: [ProviderInfo]) -> [SettingsRow] {
        let ids = Set(reported.map(\.id))
        let soon = comingSoon.filter { !ids.contains($0.id) }
        return reported.map { SettingsRow(info: $0, available: true) } + soon.map { SettingsRow(info: $0, available: false) }
    }
}

/// How the header lets the person pick a platform.
enum TabLayout: Equatable {
    /// One platform: nothing to pick, no tabs.
    case hidden
    /// Two or three: a segmented control with "All" in front.
    case segmented
    /// Four and more: a menu, which stays one control wide.
    case menu

    static func decide(_ count: Int) -> TabLayout { count <= 1 ? .hidden : count <= 3 ? .segmented : .menu }
}

/// One choice in the header.
enum ProviderTab: Hashable {
    case all
    case provider(String)

    /// The choices for these providers, in order: "All" first when there is more than one.
    static func tabs(_ providers: [ProviderInfo]) -> [ProviderTab] {
        let each = providers.map { ProviderTab.provider($0.id) }
        return TabLayout.decide(providers.count) == .hidden ? each : [.all] + each
    }

    /// ⌘1, ⌘2 … for the providers in order, the next digit for "All" (⌘3 with Vercel and Render,
    /// as before). Only digits 1–9; a choice past them has none.
    static func shortcuts(_ tabs: [ProviderTab]) -> [ProviderTab: Int] {
        let providers = tabs.filter { $0 != .all }
        var out: [ProviderTab: Int] = [:]
        for (n, t) in providers.enumerated() where n < 9 { out[t] = n + 1 }
        if tabs.contains(.all), providers.count < 9 { out[.all] = providers.count + 1 }
        return out
    }

    /// The tab to show: the remembered one when it still exists, else the first provider.
    static func resolve(_ remembered: ProviderTab, in tabs: [ProviderTab]) -> ProviderTab {
        if tabs.contains(remembered) { return remembered }
        return tabs.first { $0 != .all } ?? .all
    }
}

/// Rows of one repo, shown under a small header when there are several.
struct RepoGroup: Identifiable {
    let id: String
    let repo: String?
    let items: [Item]
    /// A header for one row would only repeat the row.
    var showsHeader: Bool { repo != nil && items.count > 1 }

    /// One spelling per repo: hosts differ in case, a `github.com/` prefix or a `.git` suffix.
    static func key(_ repo: String) -> String {
        var r = repo.lowercased()
        for p in ["https://", "http://", "git@github.com:", "github.com/"] where r.hasPrefix(p) { r.removeFirst(p.count) }
        while r.hasSuffix("/") { r.removeLast() }
        if r.hasSuffix(".git") { r.removeLast(4) }
        return r
    }

    /// The branch whose commits a row waits for: no branch named is the default, as the row shows.
    static func branch(_ ref: String?) -> String {
        guard let ref, !ref.isEmpty else { return "main" }
        return ref.hasPrefix("refs/heads/") ? String(ref.dropFirst(11)) : ref
    }

    /// Repo and branch: rows with the same one share their waiting commits and PRs.
    static func sharedKey(_ i: Item) -> String? { i.repo.map { key($0) + "#" + branch(i.ref) } }

    /// Moves every row of a repo up to the first row of that repo, keeping the order otherwise.
    static func cluster(_ rows: [Item]) -> [Item] {
        var order: [String] = [], byKey: [String: [Item]] = [:]
        for (n, i) in rows.enumerated() {
            let k = i.repo.map { "repo:" + key($0) } ?? "row:\(n)"
            if byKey[k] == nil { order.append(k) }
            byKey[k, default: []].append(i)
        }
        return order.flatMap { byKey[$0] ?? [] }
    }

    /// Next rows of the same repo, one group each; rows without a repo stand alone.
    /// A repo that a sort spreads over several places gets no header: its count would not match.
    static func groups(_ rows: [Item]) -> [RepoGroup] {
        var runs: [[Item]] = []
        for i in rows {
            if let last = runs.last?.last, let r = i.repo, let l = last.repo, key(r) == key(l) { runs[runs.count - 1].append(i) }
            else { runs.append([i]) }
        }
        var count: [String: Int] = [:]
        for run in runs { if let r = run[0].repo { count[key(r), default: 0] += 1 } }
        return runs.map { run in
            let first = run[0]
            // A repo's group keeps its id when another row of it sorts to the top: SwiftUI keeps its state.
            var id = "\(first.platform.cli)/\(first.id)"
            let split = first.repo.map { count[key($0), default: 0] > 1 } ?? false
            if let r = first.repo, run.count > 1, !split { id = "repo|\(key(r))" }
            return RepoGroup(id: id, repo: split ? nil : first.repo, items: run)
        }
    }

    /// The rows of a group whose counts an earlier row of the same repo and branch already shows.
    @MainActor static func repeated(_ rows: [Item]) -> Set<String> {
        var seen: Set<String> = [], out: Set<String> = []
        for i in rows where i.hasNewCommits {
            guard let k = sharedKey(i) else { continue }
            if !seen.insert(k).inserted { out.insert(Store.key(i)) }
        }
        return out
    }
}

extension Costs {
    /// Average build cost per day before auto-deploy was turned off and since, whole days only.
    /// `today` is not over yet: a half day would make "since" look cheaper than it is.
    /// Past the window of the costs (two weeks after `offDay`) "before" comes from the kept
    /// `baseline`, and the days are all whole days since `offDay`, not only those in the window.
    func saving(today: String) -> (before: Double, after: Double, days: Int)? {
        guard let off = offDay else { return nil }
        let after = days.filter { $0.day > off && $0.day < today }
        guard !after.isEmpty else { return nil }
        let before: Double
        if let b = measuredBaseline, b.days >= (baseline?.offDay == off ? baseline!.days : 0) { before = b.perDay }
        else if let b = baseline, b.offDay == off { before = b.perDay }
        else { return nil }
        let whole = max(after.count, Self.daysBetween(off, today).map { $0 - 1 } ?? 0)
        return (before, after.map(\.build).reduce(0, +) / Double(after.count), whole)
    }

    /// "Before" as the days in this answer show it; nil when none of them is before `offDay`.
    var measuredBaseline: Baseline? {
        guard let off = offDay else { return nil }
        let before = days.filter { $0.day < off }
        guard !before.isEmpty else { return nil }
        return Baseline(offDay: off, perDay: before.map(\.build).reduce(0, +) / Double(before.count), days: before.count)
    }

    private static let utcDays: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// Calendar days from one "2026-11-03" to another; nil for a malformed day.
    static func daysBetween(_ a: String, _ b: String) -> Int? {
        let cal = utcDays
        func d(_ s: String) -> Date? {
            let p = s.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3 else { return nil }
            return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
        }
        guard let x = d(a), let y = d(b) else { return nil }
        return cal.dateComponents([.day], from: x, to: y).day
    }

    /// What the whole days since auto-deploy went off cost less than before; nil when unknown or none.
    func saved(today: String) -> Double? {
        guard let s = saving(today: today) else { return nil }
        let v = (s.before - s.after) * Double(s.days)
        return v >= 0.5 ? v : nil
    }

    /// Build costs of the last 7 days.
    var week: Double { days.suffix(7).map(\.build).reduce(0, +) }
}

/// "7 projects · 44 PRs waiting · $41 saved": projects and PRs in one line, in the units of the
/// menu bar and the Dock badge (projects), so the three never disagree.
/// `elsewhere`: projects waiting on other platforms than this tab's (`here`); then an empty tab
/// does not claim that everything is live.
/// With `total` (the projects shown): "17 of 56 projects waiting · 46 merged PRs not live".
func waitingSummary(_ w: Store.Waiting, saved: Double?, elsewhere: Int = 0, here: String? = nil, total: Int? = nil) -> String {
    let waiting: String
    if w.projects == 0, elsewhere > 0 {
        let n = L("\(elsewhere) \(elsewhere == 1 ? "project" : "projects")", "\(elsewhere) \(elsewhere == 1 ? "Projekt" : "Projekte")")
        waiting = (here.map { L("Nothing waits on \($0)", "Auf \($0) wartet nichts") } ?? L("Nothing waits here", "Hier wartet nichts"))
            + " · " + L("\(n) on other platforms", "\(n) auf anderen Plattformen")
    } else if w.projects == 0 {
        waiting = L("Everything merged is live", "Alles Gemergte ist live")
    } else {
        let p = L("\(w.projects) \(w.projects == 1 ? "project" : "projects")", "\(w.projects) \(w.projects == 1 ? "Projekt" : "Projekte")")
        if let total, total >= w.projects {
            let of = total == 1
                ? L("1 of 1 project waiting", "1 von 1 Projekt wartet")
                : w.projects == 1
                ? L("\(w.projects) of \(total) projects waiting", "\(w.projects) von \(total) Projekten wartet")
                : L("\(w.projects) of \(total) projects waiting", "\(w.projects) von \(total) Projekten warten")
            waiting = w.prs > 0
                ? of + " · " + L("\(w.prs) merged \(w.prs == 1 ? "PR" : "PRs") not live", "\(w.prs) \(w.prs == 1 ? "gemergter PR" : "gemergte PRs") nicht live")
                : of
        } else {
            waiting = w.prs > 0
                ? p + " · " + L("\(w.prs) merged \(w.prs == 1 ? "PR" : "PRs") not live", "\(w.prs) \(w.prs == 1 ? "gemergter PR" : "gemergte PRs") nicht live")
                : p + " " + L("waiting", w.projects == 1 ? "wartet" : "warten")
        }
    }
    guard let saved else { return waiting }
    return waiting + " · " + L("\(usd0(saved)) saved", "\(usd0(saved)) gespart")
}

/// Whole dollars, as a person says it: "$41".
func usd0(_ v: Double) -> String { uiMoney(v, digits: 0) }

// MARK: - The store's side

extension Store {
    /// The providers the window shows, in the script's order.
    var enabledProviders: [ProviderInfo] { ProviderInfo.enabled(providers) }
    func isEnabled(_ p: Platform) -> Bool { enabledProviders.contains { $0.id == p.cli } }
    func provider(_ p: Platform) -> ProviderInfo? { providers.first { $0.id == p.cli } }
    /// Failed last deploys among the shown rows: title, chip, speech and repo header count alike.
    func failedCount(_ platforms: [Platform] = Platform.allCases) -> Int {
        platforms.flatMap { items[$0] ?? [] }.filter { !isHidden($0) && Row.keyFigure($0) == .failed }.count
    }

    /// Asks the script which providers exist and which are on. An older script has no such
    /// command: then it is Vercel and Render, as before.
    func loadProviders() async {
        let data = try? await Tool.run(["providers", "--json"], timeout: 20)
        let r = ProviderInfo.parse(data)
        // A hiccup (timeout, error) after a good read keeps that list: falling back to the
        // built-in one would switch platforms the person turned off back on.
        if !r.fromScript, providersFromScript { return }
        ProviderInfo.remember(r.list)
        // Remembered for the next start, so the saved lists of a switched-off platform are not shown
        // first. A failed first read neither overwrites that nor switches them back on.
        let off = Set(UserDefaults.standard.stringArray(forKey: "disabledProviders") ?? [])
        let list = r.fromScript ? r.list : ProviderInfo.withOff(r.list, off: off)
        if r.fromScript { UserDefaults.standard.set(list.filter { !$0.enabled }.map(\.id).sorted(), forKey: "disabledProviders") }
        if providers != list { providers = list }
        providersFromScript = r.fromScript
        // A platform switched off keeps no rows: it would still count as waiting.
        for p in Platform.allCases where !isEnabled(p) && !(items[p] ?? []).isEmpty { items[p] = [] }
    }

    /// Switches a provider on or off with `deploys providers enable|disable`; an error text when it failed.
    func setProvider(_ id: String, on: Bool) async -> String? {
        do { _ = try await Tool.run(["providers", on ? "enable" : "disable", id], timeout: 30) }
        catch { return error.localizedDescription }
        await loadProviders()
        // Read again with the checks of a start, so a missing login shows its setup screen.
        if on, let p = Platform.allCases.first(where: { $0.cli == id }) {
            await refreshDoctor(timeout: 60)
            if canLoad(p) { await load(p) }
        }
        return nil
    }
}
