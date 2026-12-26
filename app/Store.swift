// Deploy Center — The state of the app: lists, deploys and their queue, costs, the person's marks.

import SwiftUI
import AppKit
import Network

// MARK: - Model

@MainActor
final class Store: ObservableObject {
    @Published var items: [Platform: [Item]] = [.vercel: [], .render: []] {
        didSet {
            itemsVersion &+= 1
            waitingCache = [:]; queueTextCache = [:]; allItemsCache = Platform.allCases.flatMap { items[$0] ?? [] }
            // Rows unloaded (provider off): keep the last ticks now, an empty list is never saved.
            for p in Platform.allCases where (items[p] ?? []).isEmpty { SelectionMemory.save(p, rows: oldValue[p] ?? []) }
            scheduleSelectionSave()
        }
    }
    /// Counts the changes of `items`, for caches in views.
    private(set) var itemsVersion = 0
    /// `allItems`, rebuilt once per change of `items` instead of on every read.
    private var allItemsCache: [Item] = []
    private var selectionSaveTask: Task<Void, Never>?
    var snapshotTask: Task<Void, Never>?
    /// Writes the ticks at once (the app is quitting); the pause would never end.
    func flushSelectionSave() {
        selectionSaveTask?.cancel(); selectionSaveTask = nil
        for p in Platform.allCases { SelectionMemory.save(p, rows: items[p] ?? []) }
    }
    /// The ticks are written once the rows stop changing, not per row.
    private func scheduleSelectionSave() {
        selectionSaveTask?.cancel()
        selectionSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { self?.flushSelectionSave() }
        }
    }
    /// The platforms whose list is being read.
    @Published var loading: Set<Platform> = []
    @Published var loadError: [Platform: String] = [:]
    @Published var doctor: Doctor?
    /// Repos the person linked by hand, by `Store.key`; used where the platform names none.
    private(set) var repoLinks: [String: String] = RepoLink.load()
    /// The repo linked by hand, if any.
    func linkedRepo(_ i: Item) -> String? { repoLinks[Self.key(i)] }
    /// Links a project to a repo. Returns a message when the text is no repo, nil when it worked; empty text removes the link.
    func linkRepo(_ i: Item, _ text: String) -> String? {
        let k = Self.key(i), before = repoLinks[k]
        if text.trimmingCharacters(in: .whitespaces).isEmpty { repoLinks[k] = nil }
        else if let r = RepoLink.normalize(text) { repoLinks[k] = r }
        else { return L("That is not a repo. Use owner/name or the repo's address.", "Das ist kein Repo. Nimm owner/name oder die Adresse des Repos.") }
        RepoLink.save(repoLinks)
        // The platform's own repo wins; a repo that came from the old link follows the new one.
        if let j = items[i.platform]?.firstIndex(where: { $0.id == i.id }), items[i.platform]![j].repo == nil || items[i.platform]![j].repo == before {
            items[i.platform]![j].repo = repoLinks[k]
        }
        return nil
    }
    /// The deploy window as `deploys freeze` last said (FreezeNote polls it), for the rows' "why waiting" line.
    @Published var freezeReply: FreezeReply?
    private var rulesCache: (at: Date, rules: RulesConfig)?
    /// The rules file, read at most every 30 seconds (rows ask for it often).
    var rulesConfig: RulesConfig {
        if let c = rulesCache {
            // Read again in the background: a redraw of the rows does not wait for the disk.
            if Date().timeIntervalSince(c.at) >= 30 {
                rulesCache = (Date(), c.rules)
                Task {
                    let r = await Task.detached { RulesConfig.load() }.value
                    if r != c.rules { rulesCache = (Date(), r); objectWillChange.send() }
                }
            }
            return c.rules
        }
        let r = RulesConfig.load(); rulesCache = (Date(), r); return r
    }
    /// An observer by a shared list (deploy-center.json), as Settings > Team last read it.
    /// nil: never read yet. The last answer is kept, so a failed read at launch does not show deploy buttons again.
    @Published var teamObserver: Bool? = Bundle.main.bundleIdentifier != nil ? UserDefaults.standard.object(forKey: "teamObserver") as? Bool : nil {
        didSet { if Bundle.main.bundleIdentifier != nil { UserDefaults.standard.set(teamObserver, forKey: "teamObserver") } }
    }
    /// Projects that need others' approval (deploy-center.json), by name: set where Settings → Team reads the config.
    @Published var teamApprovals: [String: Int] = [:]
    /// What `team ask` answered, and when it was last asked, by project and commit (ApprovalRead.swift).
    @Published var approvalReads: [String: TeamAsk] = [:]
    var approvalsAsked: [String: Date] = [:]
    /// Observer mode: the window shows no deploy buttons, and the script would refuse anyway.
    var observer: Bool { doctor?.readonly == true || teamObserver == true }
    @Published var busyMessage: String?
    var busyCount = 0   // running tasks behind `busyMessage`, see `busy(_:)` in StoreMessages.swift

    @Published var doctorError: String?
    /// `deploys --version`, read once, for "Copy diagnostics".
    @Published var scriptVersion: String?
    @Published var costs: Costs?
    @Published var triggers: [Trigger] = []
    /// The platforms `deploys providers --json` reports (Vercel and Render without it), see Providers.swift.
    @Published var providers: [ProviderInfo] = ProviderInfo.withOff(ProviderInfo.builtIn, off: Set(UserDefaults.standard.stringArray(forKey: "disabledProviders") ?? []))
    @Published var providersFromScript = false

    /// Costs and stray build triggers load after the lists; neither blocks deploying.
    private var lastExtras = Date.distantPast
    private var vercelOutRounds = 0
    /// When a part last failed to load; the values from before stay and count as out of date.
    @Published var extrasFailedAt: [String: Date] = [:]
    private var extrasTask: Task<Void, Never>?
    /// When a part ("costs", "triggers") was last read fine: shown as "as of …" while a newer read fails.
    @Published var extrasLoadedAt: [String: Date] = [:]
    /// "As of 09:12" for a part whose last read failed and whose values are older; nil while it is current.
    func staleNote(_ part: String) -> String? {
        guard extrasFailedAt[part] != nil else { return nil }
        guard let at = extrasLoadedAt[part] else { return L("Could not be read", "Ließ sich nicht lesen") }
        return L("As of ", "Stand ") + at.formatted((Calendar.current.isDateInToday(at) ? Date.FormatStyle().hour().minute() : Date.FormatStyle().day().month().hour().minute()).locale(uiLocale))
    }
    /// ⌘R and the reload button: the costs, triggers and GitHub budget wait for `manualExtrasEvery`
    /// (and Low Power Mode), like the automatic refresh; the cheap status feeds are read every time.
    func loadExtrasIfDue() async {
        if Date().timeIntervalSince(lastExtras) > Timing.manualExtrasEvery, !ProcessInfo.processInfo.isLowPowerModeEnabled { await loadExtras() }
        else { await checkProviders() }
    }
    /// A second call while one runs waits for it, so ⌘R does not look done when nothing came yet.
    func loadExtras() async {
        if let t = extrasTask { await t.value; return }
        let t = Task { await readExtras() }
        extrasTask = t
        await t.value
        extrasTask = nil
    }
    private func readExtras() async {
        lastExtras = Date()
        Task { await checkProviders() }
        // Being added to (or taken off) a repo's observers list must not wait for Settings > Team.
        Task { await readTeamObserver() }
        // All three at once; each can take a minute (many API calls). A failure keeps the old values.
        let vercel = doctor?.vercelLoggedIn == true, github = doctor?.githubLoggedIn == true
        // Logged out of Vercel: the old costs would keep feeding the budget alarm. Only when the next round
        // says so too: offline, the doctor reports "not logged in" as well.
        vercelOutRounds = vercel ? 0 : vercelOutRounds + 1
        if vercelOutRounds > 1, costs != nil { costs = nil; writeSnapshot() }
        async let c = vercel ? Self.extra(["costs", "14"], Costs.self) : nil
        async let t = Self.extra(["triggers"], [Trigger].self)
        async let b = github ? Self.extra(["github-budget"], Budget.self) : nil
        if let r = await c {
            if case .success(let v) = r, !v.unread {
                costs = withBaseline(v); checkBudget(); writeSnapshot()
                PhoneLinkModel.shared.update(savingPerMonth: savingPerMonth)
            }
            if case .success(let v) = r, v.unread {
                note("costs", Result<Costs, Error>.failure(NSError(domain: "costs", code: 1, userInfo: [NSLocalizedDescriptionKey: "no day of the billing data could be read"])))
            } else { note("costs", r) }
        }
        if let r = await t { if case .success(let v) = r { triggers = v }; note("triggers", r) }
        if let r = await b { if case .success(let v) = r { GitHubUse.note(remaining: v.remaining, limit: v.limit, reset: v.reset); githubBudget = v;SavingsModel.shared.lastBudget = v; reloadWhenBudgetResets(v) }; note("github-budget", r) }
        // A part that failed is asked again after ten minutes, not only with the next full round.
        if !extrasFailedAt.isEmpty { lastExtras = Date().addingTimeInterval(min(0, 600 - Timing.extrasEvery)) }
    }

    /// The GitHub budget is (nearly) spent: one reload shortly after it resets, so the counts come
    /// back without a click. Once per reset time, so a budget still low afterwards cannot loop.
    private var budgetReloadFor: Double?
    private func reloadWhenBudgetResets(_ b: Budget, now: Date = Date()) {
        guard let wait = Self.budgetReloadDelay(b, now: now), budgetReloadFor != b.reset else { return }
        budgetReloadFor = b.reset
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !self.screensAsleep, !RefreshPause.active else { return }
            // The counts are what is missing: read the budget again, then the lists.
            self.lastExtras = .distantPast
            await self.autoRefresh()
        }
    }
    /// Only the observer flag of `config --json`, so a field the rest of Settings > Team needs cannot stop it.
    private struct ReadonlyFlag: Decodable { struct Flag: Decodable { let value: Bool }; let readonly: Flag? }
    func readTeamObserver(retry: Bool = true) async {
        if let d = await configData(), let f = (try? JSONDecoder().decode(ReadonlyFlag.self, from: d))?.readonly { teamObserver = f.value }
        else if retry, teamObserver == nil { Task { [weak self] in try? await Task.sleep(for: .seconds(30)); await self?.readTeamObserver(retry: false) } }
    }
    /// `config --json`, one read at a time: the launch asks for it from several places at once.
    private var configTask: Task<Data?, Never>?
    private func configData() async -> Data? {
        if let t = configTask { return await t.value }
        let t = Task { try? await Tool.run(["config", "--json"], timeout: 60, background: true) }
        configTask = t
        let d = await t.value
        configTask = nil
        return d
    }
    /// Keeps the cost per day before auto-deploy went off, the most days of it seen, so the saving
    /// still shows when the 14 days of `costs` no longer reach back before `offDay`.
    private func withBaseline(_ c: Costs) -> Costs {
        var c = c
        let d = UserDefaults.standard, key = "costsBaseline"
        var kept = d.data(forKey: key).flatMap { try? JSONDecoder().decode(Costs.Baseline.self, from: $0) }
        if let m = c.measuredBaseline, kept?.offDay != m.offDay || m.days >= (kept?.days ?? 0) {
            kept = m; d.set(try? JSONEncoder().encode(m), forKey: key)
        }
        c.baseline = kept?.offDay == c.offDay ? kept : nil
        return c
    }

    nonisolated private static func extra<T: Decodable & Sendable>(_ args: [String], _ type: T.Type, timeout: TimeInterval = 300) async -> Result<T, Error>? {
        do { return .success(try await Tool.json(args, as: T.self, timeout: timeout, background: true)) } catch { return .failure(error) }
    }
    private func note<T>(_ name: String, _ r: Result<T, Error>) {
        switch r {
        case .success: extrasFailedAt[name] = nil; extrasLoadedAt[name] = Date()
        case .failure(let e): extrasFailedAt[name] = Date(); Log.write("\(name): \(e.localizedDescription)")
        }
    }

    /// Once a day: commits that have waited longer than the chosen number of days (Settings).
    private func checkStale() {
        let d = UserDefaults.standard
        let days = d.integer(forKey: "staleDays")
        let today = localDay()
        guard days > 0, d.string(forKey: "lastStaleAlarm") != today,
              // Said once a day, so only when every platform has answered (or failed).
              Platform.allCases.filter(canLoad).allSatisfy({ (loadedAt[$0] != nil && !fromCache.contains($0)) || loadError[$0] != nil }) else { return }
        let old = allItems.filter { i in
            isWaiting(i)
                && (i.oldestPendingAt.map { Date().timeIntervalSince($0) > Double(days) * 86400 } ?? false)
        }
        guard !old.isEmpty else { return }
        let oldest = old.sorted { ($0.oldestPendingAt ?? .distantFuture) < ($1.oldestPendingAt ?? .distantFuture) }
        d.set(today, forKey: "lastStaleAlarm")
        let n = old.count
        say(L("\(plural(n, "project waits", "projects wait")) for more than \(days) days",
              "\(plural(n, "Projekt wartet", "Projekte warten")) schon über \(days) Tage"),
            Self.staleBody(oldest), ok: false, project: Self.staleClick)
    }

    /// "Place 2 of 5" for a queued row (only queued ones count, not the builds already running),
    /// or "waits for <backend>" for a frontend held for its backend; nil when it is alone.
    /// Every row asks on each redraw: worked out once per state of the queue, the rows and the build times (IDEEN-17 9).
    private var queueTextCache: [String: String?] = [:]
    func queueText(_ i: Item) -> String? {
        let k = Self.key(i) + "#\(maxParallel)"; if let hit = queueTextCache[k] { return hit }
        let t = queueTextNow(i); queueTextCache[k] = t; return t
    }
    private func queueTextNow(_ i: Item) -> String? {
        guard let k = queue.firstIndex(where: { Self.key($0.item) == Self.key(i) }) else { return nil }
        if let b = waitsFor(queue[k]) { return L("waits for \(b.name)", "wartet auf \(b.name)") }
        guard queue.count > 1 else { return nil }
        let place = L("place \(k + 1) of \(queue.count)", "Platz \(k + 1) von \(queue.count)")
        // A rough wait: the rounds of builds ahead of this one at the usual build time (needs a few past builds).
        let usual = durations.values.compactMap { Self.median($0) }.map { $0 / 60 }
        guard let eta = Self.queueETA(place: k + 1, parallel: maxParallel, usualMinutes: usual.isEmpty ? nil : usual.reduce(0, +) / Double(usual.count)) else { return place }
        return place + L(" (about \(eta) min)", " (etwa \(eta) Min)")
    }

    /// The month at the pace of the last 7 whole days of builds, nil without costs.
    var monthPace: Double? { costs.flatMap { Self.monthPace($0.days, today: CostsSheet.today()) } }

    // MARK: A budget per project (Vercel builds, from the week's costs), next to the monthly one

    var projectBudgets: [String: Double] { ProjectBudgets.all() }
    func projectBudget(_ i: Item) -> Double? {
        let b = projectBudgets
        return b[BudgetKey.key(platform: i.platform.cli, name: i.name)] ?? b[Self.key(i)]
    }
    func setProjectBudget(_ i: Item, _ v: Double?) {
        var b = projectBudgets
        b[Self.key(i)] = nil   // the older id-based key
        let k = BudgetKey.key(platform: i.platform.cli, name: i.name)
        if let v, v > 0, v.isFinite { b[k] = v } else { b[k] = nil }
        ProjectBudgets.write(b)
        objectWillChange.send()
    }
    /// Projects that go live only after their name is typed (FEA-030), by `Store.key`.
    private(set) var critical: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "criticalProjects") ?? [])
    func isCritical(_ i: Item) -> Bool { critical.contains(Self.key(i)) }
    func toggleCritical(_ i: Item) {
        if critical.remove(Self.key(i)) == nil { critical.insert(Self.key(i)) }
        UserDefaults.standard.set(Array(critical).sorted(), forKey: "criticalProjects")
        objectWillChange.send()
    }
    /// Projects kept out of the menu bar number, its list and the Dock badge (the window still shows them).
    /// Kept on this Mac; a different mark from "hide" and from "no notifications".
    @Published var menuMuted: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "menuMuted") ?? [])
    func isMenuMuted(_ i: Item) -> Bool { menuMuted.contains(Self.key(i)) }
    /// What the menu bar and the Dock badge leave out: hidden or muted for the menu bar.
    func menuHidden(_ i: Item) -> Bool { isHidden(i) || isMenuMuted(i) }
    /// The number on the menu bar and the Dock badge: `waiting.projects` without the muted projects.
    var menuWaitingProjects: Int { allItems.filter { isWaiting($0) && !isMenuMuted($0) }.count }
    func toggleMenuMuted(_ i: Item) {
        if menuMuted.remove(Self.key(i)) == nil { menuMuted.insert(Self.key(i)) }
        UserDefaults.standard.set(menuMuted.sorted(), forKey: "menuMuted")
    }
    /// A live deploy of a critical project asks for its name; previews and observers do not.
    /// Migrations in what waits ask for a tick first (FEA-036), in the same places.
    /// The questions a live deploy asks first (migrations, critical names), for a deploy planned for later.
    func confirmLater(_ items: [Item]) -> Bool { namesTyped(items, preview: false) }
    func namesTyped(_ items: [Item], preview: Bool, sha: String? = nil) -> Bool {
        guard !preview, !observer else { return true }
        let migrating = MigrationCheck.on ? items.filter { MigrationCheck.needed($0, sha: sha) } : []
        if !migrating.isEmpty, !MigrationCheck.confirm(migrating) { return false }
        return CriticalRunCheck.confirm(items.filter(isCritical).map { Demo.mask($0.name) })
    }
    /// Once a day per project: its pace past its own budget.
    private func checkProjectBudgets() {
        guard let c = costs, !projectBudgets.isEmpty else { return }
        let d = UserDefaults.standard, today = localDay()
        for i in items[.vercel] ?? [] {
            guard let b = projectBudget(i), let p = c.projects.first(where: { $0.name == i.name }),
                  let m = Self.projectMonth(build: p.build, days: min(c.days.count, 14)), m > b * 0.8 else { continue }
            // "Near" and "over" each get their own say a day: morning's "near" must not hide the afternoon's "over".
            let k = (m > b ? "budgetOverAlarm|" : "budgetAlarm|") + Self.key(i)
            guard d.string(forKey: k) != today else { continue }
            d.set(today, forKey: k); d.set(today, forKey: "budgetAlarm|" + Self.key(i))
            say(m > b ? L("\(i.name) over its budget", "\(i.name) über seinem Budget") : L("\(i.name) near its budget", "\(i.name) nahe an seinem Budget"),
                L("At this pace ≈ \(uiMoney(m)) a month, budget \(uiMoney(b))",
                  "Bei diesem Tempo ≈ \(uiMoney(m)) im Monat, Budget \(uiMoney(b))"), ok: false)
        }
    }

    /// Once a day: if the pace of the last 7 days passes 80 % of the monthly budget (Settings), say so.
    private func checkBudget() {
        checkProjectBudgets()
        let d = UserDefaults.standard
        let budget = d.double(forKey: "monthlyBudget")
        guard budget > 0, let days = costs?.days, let month = Self.monthPace(days, today: CostsSheet.today()) else { return }
        let today = localDay()
        guard month > budget * 0.8 else { return }
        // Past the budget is its own, second warning on a day, even after "near" was said.
        let over = month > budget, key = over ? "lastBudgetOverAlarm" : "lastBudgetAlarm"
        guard d.string(forKey: key) != today else { return }
        d.set(today, forKey: key); d.set(today, forKey: "lastBudgetAlarm")
        let m = uiMoney(month), b = uiMoney(budget)
        say(over ? L("Build costs over your budget", "Build-Kosten über dem Budget") : L("Build costs near your budget", "Build-Kosten nahe am Budget"),
            L("At this pace ≈ \(m) a month, budget \(b)", "Bei diesem Tempo ≈ \(m) im Monat, Budget \(b)"), ok: false)
    }

    /// Outages at the platforms that are on and at GitHub: a failing deploy may not be the project's fault.
    @Published var providerIssues: [String] = []
    /// The status pages the banner links to: one per platform that is on, then GitHub.
    var statusLinks: [(label: String, url: URL)] {
        enabledProviders.compactMap { p in p.statusURL.map { (p.label, $0) } }
            + ProviderInfo.watchedGitHosts(repos: allItems.map(\.repo)).compactMap { g in URL(string: g.page).map { (g.label, $0) } }
    }
    /// The status pages: their own cache, asked again with If-None-Match (a page that did not change answers with a few bytes).
    nonisolated private static let statusSession: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 512 * 1024, diskCapacity: 0)
        c.requestCachePolicy = .reloadRevalidatingCacheData
        c.httpAdditionalHeaders = ["Accept": "application/json"]
        return URLSession(configuration: c)
    }()
    /// How a status page is asked; the tests answer themselves.
    var statusFetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await Store.statusSession.data(for: $0) }
    /// The last status check: which feeds, and when; and when each feed was last read.
    private var providerChecked: (feeds: String, at: Date)?
    private var providerReadAt: [String: Date] = [:]
    /// Rows whose build failed during a provider's problem: provider → row key → name (StoreOutage.swift).
    var failedInOutage: [String: [String: String]] = [:]
    func checkProviders(now: Date = Date()) async {
        let feeds = enabledProviders.compactMap { p in p.statusFeed.map { (p.label, $0.absoluteString) } }
            + ProviderInfo.watchedGitHosts(repos: allItems.map(\.repo)).map { ($0.label, $0.feed) }
        // Every refresh and ⌘R ends here: the same pages at most every two minutes.
        let asked = feeds.map { $0.1 }.joined(separator: " ")
        if let c = providerChecked, c.feeds == asked, now.timeIntervalSince(c.at) < 120 { return }
        providerChecked = (asked, now); let fetch = statusFetch
        // (index, the issue text, or nil when fine; `failed`: the page itself could not be read)
        let found = await withTaskGroup(of: (Int, String?, Bool).self) { group -> [(Int, String?, Bool)] in
            for (k, feed) in feeds.enumerated() {
                group.addTask {
                    guard let url = URL(string: feed.1),
                          let (data, resp) = try? await fetch(URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 10)),
                          (resp as? HTTPURLResponse)?.statusCode == 200,
                          let st = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["status"] as? [String: Any],
                          let indicator = st["indicator"] as? String else { return (k, nil, true) }
                    // Planned maintenance is no outage.
                    guard indicator != "none", indicator != "maintenance" else { return (k, nil, false) }
                    // "minor" is often a part no deploy needs (email, the dashboard): the components say which.
                    if indicator == "minor", let parts = URL(string: feed.1.replacingOccurrences(of: "/status.json", with: "/components.json")),
                       let (body, answer) = try? await fetch(URLRequest(url: parts, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 10)),
                       (answer as? HTTPURLResponse)?.statusCode == 200, Self.onlyForeignComponents(body) { return (k, nil, false) }
                    return (k, "\(feed.0): \(st["description"] as? String ?? indicator)", false)
                }
            }
            var out: [(Int, String?, Bool)] = []
            for await r in group { out.append(r) }
            return out
        }
        // A status page that could not be read says nothing: what it said before stays, for 30 minutes.
        for r in found where !r.2 { providerReadAt[feeds[r.0].0] = now }
        let recent = found.filter { $0.2 && now.timeIntervalSince(providerReadAt[feeds[$0.0].0] ?? .distantPast) < 1800 }
        let kept = recent.compactMap { r in providerIssues.first { $0.hasPrefix(feeds[r.0].0 + ":") }.map { (r.0, $0) } }
        let issues = (found.compactMap { r in r.1.map { (r.0, $0) } } + kept).sorted { $0.0 < $1.0 }.map(\.1)
        if providerIssues != issues { providerIssues = issues }
        announceOutageOver(found.filter { !$0.2 && $0.1 == nil }.map { feeds[$0.0].0 })
    }

    /// Words in a status page component's name that no build or deploy depends on. A name not listed here counts.
    nonisolated private static let foreignComponentWords: Set<String> = [
        "email", "emails", "mail", "dashboard", "documentation", "docs", "support", "billing", "marketing", "community", "forum",
        "notifications", "copilot", "codespaces", "issues"]
    /// True when a `components.json` names trouble and all of it is foreign to deploys (planned maintenance
    /// is no trouble). False when nothing is flagged or the answer cannot be read: then the page's word counts.
    nonisolated static func onlyForeignComponents(_ data: Data) -> Bool {
        guard let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["components"] as? [[String: Any]] else { return false }
        // A group only repeats the worst of its children.
        let hit = list.filter { ($0["group"] as? Bool) != true && !["operational", "under_maintenance"].contains($0["status"] as? String ?? "operational") }
        return !hit.isEmpty && hit.allSatisfy { c in
            let words = (c["name"] as? String ?? "").lowercased().replacingOccurrences(of: "e-mail", with: "email").split { !$0.isLetter }
            return words.contains { foreignComponentWords.contains(String($0)) }
        }
    }

    // MARK: Autofix and auto-deploy allowances, read with the lists (both are local and cheap)

    @Published var autofix: AutofixReport? { didSet { fireIndex = Dictionary(grouping: autofix?.fires ?? [], by: \.project) } }
    /// Fires by project name, so a redraw does not scan every fire for every row.
    private(set) var fireIndex: [String: [AutofixReport.Fire]] = [:]
    @Published var allowances: [AutoDeployAllowance] = [] { didSet { watchAllowanceEnd() } }
    /// Rows being handed to Claude right now (`Store.key`), for disabling the button.
    @Published var autofixRunning: Set<String> = []
    /// In `autofixRunning` while Settings runs `deploys autofix` for every failed build.
    static let autofixAllKey = "*"
    /// A row's hand-over runs, or one for all of them: either way the script's lock is taken.
    func autofixBusy(_ i: Item) -> Bool { autofixRunning.contains(Self.key(i)) || autofixRunning.contains(Self.autofixAllKey) }
    /// The last answer of "Fix with Claude" per row, for the details sheet.
    @Published var autofixResult: [String: Message] = [:]

    /// Bug scans by the local Claude Code CLI (`deploys scan`), and the repos being started right now.
    @Published var scan: ScanReport?
    @Published var scanStarting: Set<String> = []
    private var scanPoll: Task<Void, Never>?

    func loadScanStatus() async {
        if case .success(let r)? = await Self.extra(["scan", "status", "--json"], ScanReport.self) { scan = r }
        // While a scan runs, look again every 20 seconds; it takes minutes, the app must not block.
        if scan?.anyRunning == true, scanPoll == nil {
            scanPoll = Task { [weak self] in
                var failed = 0   // reads in a row: longer pauses, then it stops (the next refresh starts it again)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20 << min(failed, 3)))
                    guard let self else { return }
                    if !self.online || self.screensAsleep || RefreshPause.active { continue }
                    if case .success(let r)? = await Self.extra(["scan", "status", "--json"], ScanReport.self) { self.scan = r; failed = 0 }
                    else { failed += 1 }
                    if self.scan?.anyRunning != true || failed >= 6 { self.scanPoll = nil; return }
                }
            }
        }
    }
    func scanRun(_ i: Item) -> ScanReport.Run? { scan?.newest(repo: i.repo) }
    func checkRun(_ i: Item) -> ScanReport.Check? { scan?.newestCheck(repo: i.repo) }
    @Published var checkLeaks: [String: [CheckDetails.Leak]] = [:]
    func canCheck(_ i: Item) -> Bool {
        guard let r = i.repo, scan?.tools?.any != false else { return false }
        return !scanStarting.contains("check:" + r) && checkRun(i)?.running != true
    }

    /// The secrets of a check, for the details sheet. Never sent anywhere.
    func loadLeaks(_ c: ScanReport.Check) async {
        guard (c.gitleaks ?? 0) > 0, checkLeaks[c.id] == nil else { return }
        if case .success(let d)? = await Self.extra(["check", "show", c.id], CheckDetails.self) { checkLeaks[c.id] = d.leaks }
    }
    func canScan(_ i: Item) -> Bool {
        guard let r = i.repo, !observer else { return false }
        return !scanStarting.contains(r) && scanRun(i)?.running != true
    }

    /// "Find bugs with Claude": `deploys scan start <repo> <branch>`, detached; the result comes as a PR.
    func scanForBugs(_ i: Item, findings: Bool = false) async {
        guard let repo = i.repo, canScan(i) else { return }
        let key = Self.key(i), name = Demo.mask(i.name)
        if let s = scan, !s.installed || !s.loggedIn {
            tell(L("\(name): bug scan not possible", "\(name): Bug-Scan nicht möglich"),
                 s.installed ? L("Claude Code is not logged in. In Terminal: claude login", "Claude Code ist nicht angemeldet. Im Terminal: claude login")
                             : L("Claude Code is not installed. In Terminal: npm i -g @anthropic-ai/claude-code", "Claude Code ist nicht installiert. Im Terminal: npm i -g @anthropic-ai/claude-code"),
                 ok: false, key: key, command: s.installed ? "claude login" : nil)
            return
        }
        guard Self.safeArg(repo), Self.safeArg(i.ref ?? "main") else {
            tell(L("\(name): bug scan not started", "\(name): Bug-Scan nicht gestartet"), L("The repo or branch name starts with \"-\".", "Repo- oder Branchname beginnt mit \"-\"."), ok: false, key: key)
            return
        }
        scanStarting.insert(repo); defer { scanStarting.remove(repo) }
        do {
            var args = ["scan", "start", repo, i.ref ?? "main"]
            if findings, let c = checkRun(i), c.status == "done", c.fixable > 0 { args += ["--findings", c.id] }
            _ = try await Tool.run(args, timeout: 120)
            tell(L("\(name): Claude is looking for bugs", "\(name): Claude sucht nach Bugs"),
                 L("takes 10–30 minutes; fixes come as a pull request, nothing is merged or deployed",
                   "dauert 10–30 Minuten; Fixes kommen als Pull Request, nichts wird gemergt oder deployt"), ok: true, key: key)
        } catch {
            tell(L("\(name): bug scan not started", "\(name): Bug-Scan nicht gestartet"), error.localizedDescription, ok: false, key: key)
        }
        await loadScanStatus()
    }

    /// When `autofix sync` last ran, so a refresh every few seconds does not ask GitHub every time.
    private var lastAutofixSync = Date.distantPast

    func loadAgentStatus() async {
        await loadScanStatus()
        // A hand-over still marked "fixing": bring it up to date with its PR first. The 10-minute
        // job does this too, but it may not be running, and then a merged fix said "fixing" for hours.
        // Before the first status (nil): once, which also loads a schedule launchd dropped.
        if autofix?.fires.contains(where: { RowAutofix.needsSync($0) }) ?? true,
           Date().timeIntervalSince(lastAutofixSync) > Timing.autofixSync {
            lastAutofixSync = Date()
            // A failure is logged and marked, so a "fixing" that does not move has a reason somewhere;
            // a script without `autofix sync`, or one that failed, is not asked again for an hour.
            do { _ = try await Tool.run(["autofix", "sync"], timeout: 90); extrasFailedAt["autofix-sync"] = nil }
            catch is CancellationError {}
            catch {
                lastAutofixSync = Date().addingTimeInterval(Timing.autofixBackoff)
                extrasFailedAt["autofix-sync"] = Date(); Log.write("autofix sync: \(error.localizedDescription)")
            }
        }
        // Both are local files: seconds, not the 300 s of the costs.
        async let a = Self.extra(["autofix", "status", "--json"], AutofixReport.self, timeout: 30)
        async let g = Self.extra(["guard", "status", "--json"], AllowanceReport.self, timeout: 30)
        // A script without these commands: nothing is shown, nothing is said. A failed read keeps
        // the last good answer, so rows do not flip to "not allowed" for a hiccup.
        if case .success(let r)? = await a { autofix = r; preselectMergedFixes() }
        // A failure keeps the last allowances: their badge warns about costs. The end reminders follow a read that worked.
        if case .success(let r)? = await g {
            if r.allowances != allowances { allowances = r.allowances }
            AllowanceReason.sync(r.allowances)
        }
    }

    /// Hand-overs the person waved away ("No fix PR" read and done with), kept on this Mac.
    @Published private(set) var dismissedFires: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "autofixDismissed") ?? [])
    /// Oldest first, so the cap of 100 drops the oldest, not random ones.
    private var dismissedOrder: [String] = UserDefaults.standard.stringArray(forKey: "autofixDismissed") ?? []
    nonisolated static func fireKey(_ i: Item, _ f: AutofixReport.Fire) -> String { "\(i.platform.cli)/\(i.name)@\(Int(f.at))" }
    /// Hides the row's autofix chip until a newer hand-over; the button is free again.
    func dismissAutofix(_ i: Item) {
        guard let f = newestFire(for: i) else { return }
        let key = Self.fireKey(i, f)
        dismissedOrder.removeAll { $0 == key }; dismissedOrder.append(key)
        if dismissedOrder.count > 100 { dismissedOrder.removeFirst(dismissedOrder.count - 100) }
        dismissedFires = Set(dismissedOrder)
        UserDefaults.standard.set(dismissedOrder, forKey: "autofixDismissed"); stopAutofix(i)
    }
    func allowance(_ i: Item, now: Date = Date()) -> AutoDeployAllowance? {
        allowances.first { $0.covers(i) && $0.expiresAt > now }
    }
    /// Redraws the banner and the chips the moment the next allowance runs out.
    private var allowanceTimer: Task<Void, Never>?
    func watchAllowanceEnd() {
        allowanceTimer?.cancel()
        guard let next = activeAllowances.map(\.expiresAt).min() else { return }
        allowanceTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, next.timeIntervalSinceNow) + 1) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.objectWillChange.send()
            self.watchAllowanceEnd()
        }
    }
    var activeAllowances: [AutoDeployAllowance] { allowances.filter { $0.expiresAt > Date() } }
    /// Failed builds a Claude session is working on, over both platforms (the menu bar).
    var fixingCount: Int {
        guard autofix != nil else { return 0 }
        return allItems.filter { if case .fixing? = autofixState($0) { return true } else { return false } }.count
    }
    /// The button: the last deploy failed and no session or fix PR is on it already.
    /// Switching a platform on or off, with the script's words when it did not work.
    func switchProvider(_ id: String, on: Bool) async {
        if let e = await setProvider(id, on: on) { show(Toast(text: Tool.shorten(LogTools.maskSecrets(e)), ok: false)) }
    }
    /// The app set to another language than the Mac: said once, so it is not a riddle.
    private func noteLanguageOnce() {
        let key = "languageNoticeShown"
        guard Bundle.main.bundleIdentifier != nil, AppLanguage.chosen != .system,
              AppLanguage.chosen.resolved != AppLanguage.system.resolved, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        show(Toast(text: L("The app is set to another language than your Mac", "Die App ist auf eine andere Sprache als dein Mac gestellt"), ok: true,
                   undoLabel: L("Settings", "Einstellungen"), undo: { [weak self] in self?.openSettings(.general) }))
    }
    func canFixWithClaude(_ i: Item) -> Bool {
        guard !observer, i.lastFailed, i.repo != nil, !i.state.isActive else { return false }
        // .noPR too: the script does not hand the same failed build over twice. Except on this Mac (a local run that
        // ended, or a cloud hand-over the local engine takes over): the script tries again then.
        if case .noPR? = autofixState(i), autofix?.engine == "local", let f = autofixFire(i), f.localEnded || !f.isLocal { return true }
        switch autofixState(i) {
        // A session or a PR is on it, or autofix cannot work on this repo.
        case .fixing?, .prOpen?, .merged?, .noPR?, .unsupported?: return false
        // Waiting for a rate limit or not started, or handed back: no session works on it, so a try by hand is fine.
        default: return true
        }
    }

    /// Rows whose tick by a fix was taken back because it was no longer safe: ticked again once it is.
    var heldFixTicks: Set<String> = []

    /// A merged fix ticks its row once, so deploying it is one click; unticking is respected. Not before `fixMayTick`,
    /// and such a tick goes again when a later read says otherwise. The person's own ticks are left alone.
    func preselectMergedFixes(rolledBack: Data? = try? Data(contentsOf: RolledBack.url)) {
        guard !observer else { return }   // nothing to deploy from this Mac
        let d = UserDefaults.standard
        let before = d.stringArray(forKey: "autofixPreselected") ?? []
        var seen = before
        var current = Set<String>()
        for p in Platform.allCases {
            var rows = items[p] ?? []   // changed locally, written back once
            var touched = false
            for k in rows.indices {
                let i = rows[k], rowKey = Self.key(i)
                let safe = Self.fixMayTick(i, rolledBack: rolledBack)
                if i.tickedByFix, !safe { rows[k].selected = false; touched = true; heldFixTicks.insert(rowKey) }
                guard case .merged(let sha, _, _)? = autofixState(i), i.deployable, !i.state.isActive, !isHidden(i) else { continue }
                let key = RowAutofix.preselectKey(i, sha: sha)
                current.insert(key)
                let new = !seen.contains(key)
                guard safe, new || heldFixTicks.contains(rowKey) else { continue }
                heldFixTicks.remove(rowKey)
                if !rows[k].selected { rows[k].selected = true; rows[k].tickedByFix = true; touched = true }
                guard new else { continue }
                seen.append(key)
                Notify.remind(L("\(Demo.mask(i.name)): fix merged", "\(Demo.mask(i.name)): Fix gemergt"),
                              L("It is ticked; deploy it now?", "Er ist angehakt; jetzt deployen?"), id: "fixmerged-" + rowKey)
            }
            if touched { items[p] = rows }
        }
        let kept = Self.keepPreselected(seen, current: current)
        if kept != before { d.set(kept, forKey: "autofixPreselected") }
    }
    /// "Fix with Claude": `deploys autofix --only <platform> <project>`, the answer as a toast.
    func fixWithClaude(_ i: Item) async {
        let key = Self.key(i)
        guard !autofixBusy(i) else { return }
        if let r = autofix, !r.ready { offerAutofixSetup(); return }
        let name = Demo.mask(i.name)
        guard Self.safeArg(i.name) else { tell(L("\(name): not handed to Claude", "\(name): nicht an Claude übergeben"), L("The name starts with \"-\".", "Der Name beginnt mit \"-\"."), ok: false, key: key); return }
        autofixRunning.insert(key); defer { autofixRunning.remove(key) }
        var handed = false
        do {
            let out = String(data: try await Tool.run(["autofix", "--only", i.platform.cli, i.name], timeout: 300), encoding: .utf8) ?? ""
            let last = out.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            tell(L("\(name): handed to Claude", "\(name): an Claude übergeben"), last, ok: true, key: key)
            handed = true
        } catch {
            let msg = error.localizedDescription
            if Self.autofixNotSetUp(error) { offerAutofixSetup(); return }
            // The script's exit codes (AF_* in deploys); the text only for an older script.
            let why: String
            switch (error as? ToolError)?.exitCode {
            case 2: why = L("The build is not failed (any more).", "Der Build ist nicht (mehr) fehlgeschlagen.")
            case 3: why = L("This build was handed over already.", "Dieser Build wurde schon übergeben.")
            case 4: why = L("The daily limit of hand-overs is reached.", "Das Tageslimit der Übergaben ist erreicht.")
            case 6: why = L("Autofix is running already; try again in a minute.", "Autofix läuft gerade; in einer Minute nochmal versuchen.")
            default: why = msg
            }
            tell(L("\(name): not handed to Claude", "\(name): nicht an Claude übergeben"), why, ok: false, key: key)
        }
        await loadAgentStatus()
        // The session or pull request is known now: one click from the toast.
        if handed, !Demo.on, let a = autofixState(i), let u = AgentChips.link(a) {
            show(Toast(text: L("\(name): Claude is on it", "\(name): Claude ist dran"), ok: true,
                       undoLabel: L("Open", "Öffnen"), undo: { SafeLink.open(u) }), logged: true)
        }
    }

    /// A name from an API that the script would read as an option ("-x", "--all") is never passed on.
    nonisolated static func safeArg(_ s: String) -> Bool { !s.isEmpty && !s.hasPrefix("-") }
    /// `autofix --only` exits 5 without a routine or its token; the text is only the fallback of an older script.
    nonisolated static func autofixNotSetUp(_ error: Error) -> Bool {
        if let e = error as? ToolError, e.exitCode == 5 { return true }
        return error.localizedDescription.localizedCaseInsensitiveContains("no routine")
    }

    /// A toast and a line in the messages, names scrubbed in demo mode.
    func tell(_ title: String, _ body: String, ok: Bool, key: String, command: String? = nil) {
        let b = Demo.scrub(body, items: allItems)
        let text = LogTools.maskSecrets(title + (b.isEmpty ? "" : " – " + b))
        // Once, masked: show() would log a second copy (without the project) when not told it is logged.
        show(Toast(text: text, ok: ok, undoLabel: command.map { _ in L("Run in Terminal", "Im Terminal ausführen") }, undo: command.map { c in { _ = TerminalRun.open(c) } }), logged: true)
        let m = Message(date: Date(), text: text, ok: ok, project: key)
        log(m); autofixResult[key] = m
    }

    private func offerAutofixSetup() {
        show(Toast(text: L("Autofix is not set up: no routine yet", "Autofix ist nicht eingerichtet: noch keine Routine"), ok: false,
                   undoLabel: L("Open Settings", "Einstellungen öffnen"), undo: { [weak self] in
            self?.openSettings(.claude, anchor: "autofix")
        }))
    }

    /// A tab of Settings (and a part of it) to open; the main window opens it with SwiftUI's
    /// `openSettings`, see ContentView. No private selector.
    @Published var settingsRequest: SettingsTab?
    func openSettings(_ tab: SettingsTab, anchor: String? = nil) {
        SettingsNav.prepare(tab, anchor: anchor)
        NSApp.activate(ignoringOtherApps: true)
        settingsRequest = tab
        // No main window to take it (menu bar only): the app menu's own Settings item (⌘,) is clicked.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, self.settingsRequest != nil else { return }
            self.settingsRequest = nil
            Self.clickSettingsMenuItem()
        }
    }
    private static func clickSettingsMenuItem() {
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let k = menu.items.firstIndex(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }) else { return }
        menu.performActionForItem(at: k)
    }

    /// When each list was last read, and which ones are still the copy from the last run.
    @Published var loadedAt: [Platform: Date] = [:]
    @Published var fromCache: Set<Platform> = []
    @Published var listAccount: [Platform: String] = [:]   // AccountTags

    /// The last failed read of a list. Unlike `loadError` it stays while a reload runs and goes only
    /// when a read succeeds; the list in `items` is never dropped for it (it is the last good copy).
    struct LoadFailure: Equatable { let message: String; let at: Date }
    @Published var lastLoadError: [Platform: LoadFailure] = [:]

    /// What the list of a platform is right now.
    enum ListState: Equatable {
        case notLoaded          // nothing read yet in this run and no saved copy
        case cached(Date?)      // the copy saved by the last run (its time, if known)
        case fresh(Date)        // read in this run
    }
    func listState(_ p: Platform) -> ListState {
        if fromCache.contains(p) { return .cached(loadedAt[p]) }
        if let at = loadedAt[p] { return .fresh(at) }
        return .notLoaded
    }

    // MARK: Cache — the last lists, so the window is full at once instead of after 10 seconds

    nonisolated static let cacheDir: URL = AppDirs.caches
    private func cacheURL(_ p: Platform) -> URL { Self.cacheDir.appendingPathComponent("\(p.cli)-v2.json") }

    private func readCache() {
        // Not the copy of a platform switched off at the last start (the provider list comes later).
        let off = Set(UserDefaults.standard.stringArray(forKey: "disabledProviders") ?? [])
        for p in Platform.allCases where !off.contains(p.cli) {
            guard let data = try? Data(contentsOf: cacheURL(p)) else { continue }
            guard let list = try? Self.decode(p, data) else {
                Log.write("cache of \(p.rawValue) unreadable, removed")
                try? FileManager.default.removeItem(at: cacheURL(p))
                continue
            }
            items[p] = SelectionMemory.restore(list, remembered: SelectionMemory.load(p), byFix: SelectionMemory.byFix(p))
            fromCache.insert(p)
            loadedAt[p] = (try? FileManager.default.attributesOfItem(atPath: cacheURL(p).path)[.modificationDate]) as? Date
        }
    }

    /// Rows of the last answer that could not be read, by platform (0 = all read).
    @Published var droppedRows: [Platform: Int] = [:]
    private func writeCache(_ p: Platform, _ data: Data) {
        // Project, repo and commit texts: readable by this user only, like the messages. Off the main thread.
        let url = cacheURL(p), same = cached[p] == data
        cached[p] = data
        PrivateFile.ordered.async {   // in order: an older answer never lands after a newer one
            // The same answer again: only its time moves (it is the "as of" of the next start).
            if same, (try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)) != nil { return }
            try? PrivateFile.write(data, to: url)
        }
    }
    /// The last answer written to each cache file in this run.
    private var cached: [Platform: Data] = [:]

    /// Started once, by whichever comes first: the window or the menu bar. The refresh loop lives
    /// here and not in a view, so the menu bar stays true while the window is closed.
    private var booted = false
    func boot() {
        guard !booted else { return }
        booted = true; Store.current = self   // for the Shortcuts actions (AppIntents.swift)
        if UserDefaults.standard.bool(forKey: "hideDock") { NSApp.setActivationPolicy(.accessory) }
        Task.detached(priority: .utility) { LogoCache.sweep() }
        startNetworkWatch()
        // The shared team file once at launch: observer mode and approvals show in "why is it waiting" without opening Settings.
        Task { if let d = await configData(), let c = try? JSONDecoder().decode(TeamConfig.self, from: d) {
            teamObserver = c.readonly.value; teamApprovals = Dictionary(c.guarded.map { ($0.name, $0.approvals) }, uniquingKeysWith: { a, _ in a }) } }
        Task.detached(priority: .utility) { PrivateFile.sweepTemp(in: [Self.cacheDir, QuitApps.configDir, QuitApps.configDir.appendingPathComponent("perf")]) }
        if !UserDefaults.standard.bool(forKey: "migratedCacheV2") {
            for p in Platform.allCases { try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent("\(p.cli)-v1.json")) }
            UserDefaults.standard.set(true, forKey: "migratedCacheV2")
        }
        Journal.migrate()
        Notify.record = { [weak self] m in if let list = Message.noting(m, in: self?.messages ?? []) { self?.messages = list } }
        // The Cancel of the rollback countdown (see countDownToRollback).
        NotifyRouter.shared.install()
        AwayWatch.shared.start(self)
        NotifyRouter.shared.onCancel = { [weak self] id in self?.cancelRollback(String(id.dropFirst(Store.rollbackPrefix.count))) }
        // A click on "X is live" / "X failed" brings the window up on that project.
        NotifyRouter.shared.onOpen = { [weak self] project in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            if let project, project.hasPrefix("search:") {
                PaletteCenter.shared.searchRequest = (PaletteCenter.shared.searchRequest.n + 1, String(project.dropFirst(7)))
            } else if let project { self.pendingShow = ShowRequest(name: project, key: nil) }
            // An open window comes to the front; only without one is a new one asked for.
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) {
                w.makeKeyAndOrderFront(nil)
            } else {
                self.windowRequest += 1
                // Menu bar off and no window: nobody listens. A reopen makes SwiftUI open the main window.
                if !(UserDefaults.standard.object(forKey: "showMenuBar") as? Bool ?? true) {
                    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
                }
            }
        }
        // "Show log" / "Roll back …" in a failure's notification: the window, then the log or the question.
        NotifyRouter.shared.onAction = { [weak self] action, key in
            guard let self else { return }
            // "Turn off" works in the background; it needs no window.
            if action == NotifyRouter.autoOffAction { self.withRow(key) { _ in self.turnOffAutoDeploy(key: key) }; return }
            if action == NotifyRouter.openSiteAction {
                self.withRow(key) { if let u = $0.link.flatMap(URL.init(string:)) { SafeLink.open(u) } }
                return
            }
            NotifyRouter.shared.onOpen?(nil)
            if action == NotifyRouter.logAction { self.withRow(key) { _ in self.pendingLog = key } }
            else if action == NotifyRouter.digestAction { PaletteCenter.shared.ask("messages") }
            else if self.observer { return }
            else if action == NotifyRouter.retryAction { self.withRow(key) { self.pendingAskDeploy = $0 } }
            else if action == NotifyRouter.fixAction { self.withRow(key) { i in Task { await self.fixWithClaude(i) } } }
            else if action == NotifyRouter.rollbackAction { self.withRow(key) { _ in self.pendingRollback = key } }
        }
        // Back in the app: the failures were seen, their second reminders go.
        // The window comes to the front: lists older than a couple of minutes are read at once, not at the next round.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Notify.dropEscalations(); Notify.clearDeliveredSuccesses() }
            Task { @MainActor in
                guard let self, !RefreshPause.active, Self.frontRefreshDue(since: self.lastAutoRefresh) else { return }
                await self.autoRefresh()
            }
        }
        SinceDigest.install(self)   // after a long break: a card with what happened meanwhile (deploys since)
        // After sleep the lists can be hours old, and the daily reminder may be overdue.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.woke(always: true) }
        }
        // The sleep time tells the quiet digest whether its note fell into sleep (QuietDigest.stale).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: QuietDigest.sleptKey)
        }
        // Screens off: nobody looks, so no refresh; on wake one, if it is due.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screensAsleep = true; PollPace.screensAsleep = true }
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.screensAsleep = false; PollPace.screensAsleep = false
                self.woke(always: false)
            }
        }
        // More builds at once in Settings: start what waits now, not when a running deploy ends.
        knownParallel = maxParallel
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Every write to the preferences posts this (build times, site checks …): look first, start nothing.
            MainActor.assumeIsolated {
                guard let self, self.maxParallel != self.knownParallel else { return }
                self.knownParallel = self.maxParallel; self.pump()
            }
        }
        // LOG-108: decided before Settings can switch a new link on.
        PhoneLinkModel.migrateGitHubAtLaunch()
        Task {
            await start()
            // The phone's keys at launch, with or without a window, and again once a day below
            // (a new Render key or `gh auth refresh` reaches the phone without opening Settings).
            await PhoneLinkModel.shared.pushIfStale()
            RemoteModel.shared.start()   // the iPhone's commands (docs/REMOTE.md)
            // Short naps, so a new interval in Settings counts at once and not after the old one ran out.
            var last = Date()
            while !Task.isCancelled {
                // A loose timer lets macOS bundle wake-ups.
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(15))
                siteRoundIfDue()   // its own interval, also while the screens sleep
                // Screens asleep: nobody looks; one round when they wake (below). Low Power Mode or a
                // low GitHub budget: less often (effectiveRefreshMinutes).
                // A refresh in between (the window came to the front, the Mac woke) counts as a round too.
                guard !screensAsleep, !RefreshPause.active, online, Self.refreshDue(since: max(last, lastAutoRefresh), minutes: effectiveRefreshMinutes) else { continue }
                last = Date()
                await autoRefresh()
                await PhoneLinkModel.shared.pushIfStale()
                remindIfDue(); summaryIfDue(); WindowReminder.checkIfDue(store: self)
            }
        }
    }
    private var lastAutoRefresh = Date()

    // effectiveRefreshMinutes, refreshMinutes(base:…) and frontRefreshDue: PollPace.swift.

    private var knownParallel = 0
    private var screensAsleep = false

    /// Mac wake and screen wake come together: one round, after the network had its moment.
    /// `always`: the Mac slept, so the lists are read even when the interval has not passed.
    private var wakeTask: Task<Void, Never>?
    private var wokeAlways = false
    private func woke(always: Bool) {
        wokeAlways = wokeAlways || always
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.wakeTask = nil   // the round itself is never cancelled
            let due = self.wokeAlways || Self.refreshDue(since: self.lastAutoRefresh, minutes: self.effectiveRefreshMinutes)
            self.wokeAlways = false
            self.askDoctorSoon()
            // Still offline: the network monitor reads the lists when it is back.
            if due, self.online, !RefreshPause.active { await self.autoRefresh() }
            self.remindIfDue(); self.summaryIfDue(); WindowReminder.checkIfDue(store: self); Notify.catchUpDigest()
        }
    }

    /// Minutes between automatic reloads (Settings).
    var refreshMinutes: Int {
        let m = UserDefaults.standard.integer(forKey: "refreshMinutes")
        return m >= 5 ? m : 15
    }

    /// One start at a time: "Try again" and a refresh without a doctor wait for the one running.
    private var startTask: Task<Void, Never>?
    func start() async {
        if let t = startTask { await t.value; return }
        let t = Task { await runStart() }
        startTask = t
        await t.value
        startTask = nil
    }
    /// A doctor that failed at launch is asked again like a failed list (25 s, 50 s …).
    private var doctorAttempts = 0
    private var doctorRetry: Task<Void, Never>?
    private func retryStart() {
        let delay = Self.retryDelay(attempt: doctorAttempts)
        guard booted, delay > 0, doctorRetry == nil else { return }
        doctorAttempts += 1
        doctorRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.doctorRetry = nil
            if self.doctorError != nil { await self.start() }
        }
    }
    private func runStart() async {
        if items.values.allSatisfy({ $0.isEmpty }) { readCache() }
        do {
            doctor = try await Tool.json(["doctor"], as: Doctor.self); doctorError = nil
            doctorAttempts = 0; doctorRetry?.cancel(); doctorRetry = nil
            // The age of a login counts from the first launch that saw it, not from the first visit to Settings.
            if let d = doctor { TokenAge.save(TokenAge.update(TokenAge.load(), signedIn: ["vercel": d.vercelLoggedIn, "render": d.renderKey])) }
        } catch {
            doctorError = error.localizedDescription; retryStart(); return
        }
        guard doctor?.jq == true else { return }
        // Before anything that asks `observer`: a team observer Mac must not act as a normal one in the meantime.
        Task { await readTeamObserver() }
        if scriptVersion == nil {
            Task { if let v = try? await Tool.run(["--version"], timeout: 10) {
                scriptVersion = String(decoding: v, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
        }
        await loadProviders()
        noteLanguageOnce()
        // Both at once: each takes several seconds. A platform switched off in Settings is not read.
        let v = canLoad(.vercel), r = canLoad(.render)
        async let a: Void = v ? load(.vercel) : ()
        async let b: Void = r ? load(.render) : ()
        async let s: Void = loadAgentStatus()
        _ = await (a, b, s)
        preselectMergedFixes()   // the rows may have come after the agent status
        await loadExtras()
    }

    /// A deploy being followed, kept on disk until it ends: after a crash or an update restart the
    /// app follows it on (a "live" message, the journal line) instead of forgetting it.
    struct Followed: Codable, Equatable {
        let platform: String, id: String, deployId: String, startedAt: Double
        let preview: Bool, rolledBack: Bool, sha: String?
    }
    nonisolated private static let followedKey = "followedDeploys"
    nonisolated static func readFollowed() -> [String: Followed] {
        UserDefaults.standard.data(forKey: followedKey).flatMap { try? JSONDecoder().decode([String: Followed].self, from: $0) } ?? [:]
    }
    private func writeFollowed(_ all: [String: Followed]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.followedKey)
    }
    private func remember(_ f: Followed) { var all = Self.readFollowed(); all["\(f.platform)/\(f.id)"] = f; writeFollowed(all) }
    private func forget(_ p: Platform, _ id: String) {
        var all = Self.readFollowed()
        guard all.removeValue(forKey: "\(p.cli)/\(id)") != nil else { return }
        writeFollowed(all)
    }
    private var resumed: Set<Platform> = []
    /// Once per platform and run, after its first list that was really read: what was followed before the
    /// restart. A list that could not be read yet keeps its entries for the next try.
    private func resumeFollowed() {
        var all = Self.readFollowed()
        let ready = Platform.allCases.filter { !resumed.contains($0) && loadedAt[$0] != nil && !fromCache.contains($0) }
        guard !ready.isEmpty else { return }
        ready.forEach { resumed.insert($0) }
        for (key, f) in all {
            guard let p = ready.first(where: { $0.cli == f.platform }) else { continue }
            guard let k = items[p]?.firstIndex(where: { $0.id == f.id }), items[p]![k].state == .idle else { all[key] = nil; continue }
            // Older than two hours: not followed any more, but how it ended still goes into the journal.
            guard Date().timeIntervalSince1970 - f.startedAt < 7200 else {
                all[key] = nil
                let item = items[p]![k]
                Task { await journalLate(item, f) }
                continue
            }
            items[p]![k].deployId = f.deployId
            items[p]![k].startedAt = Date(timeIntervalSince1970: f.startedAt)
            items[p]![k].state = .running(L("followed again after a restart", "nach dem Neustart weiter verfolgt"))
            let item = items[p]![k]
            rowNames[key] = item.name   // so the result is journaled even when the row leaves the list
            queueBatch.insert(item.id)
            // It takes a slot like any deploy, so no more than `maxParallel` build at once.
            running += 1; runningOn[p, default: 0] += 1
            Task {
                defer { running -= 1; runningOn[p, default: 0] -= 1; pump() }
                try? await follow(item, deployId: f.deployId, url: item.link, preview: f.preview, rolledBack: f.rolledBack, sha: f.sha, resumed: true)
            }
        }
        writeFollowed(all)
        holdAwake()
    }

    private func journalLate(_ item: Item, _ f: Followed) async {
        guard let s = await status(item, f.deployId).reply, let state = s.state?.lowercased() else { return }
        let result: String
        // Held back by Vercel's Deployment Checks: not live. Still running: nothing to write down yet.
        let word = DeployWord(state)
        let held = word == .ready && s.checks != nil && !f.preview
        if held, s.checks == "pending" { return }
        switch word {
        case .ready where held: result = "skipped"
        case .ready, .live, .succeeded: result = f.preview ? "preview" : f.rolledBack ? "rollback" : "live"
        case .error, .blocked, .staged, .buildFailed, .updateFailed, .preDeployFailed: result = "failed"
        case .canceled, .deactivated: result = "cancelled"
        default: return
        }
        Journal.append(JournalEntry(platform: item.platform.rawValue, name: item.name, result: result, seconds: nil,
                                    detail: word == .deactivated ? L("Replaced by a newer deploy", "Durch einen neueren Deploy ersetzt") : s.error, sha: f.sha, deployId: f.deployId))
    }

    /// The platform is on and its login is there: the same rule at start and on every refresh.
    func canLoad(_ p: Platform) -> Bool {
        guard isEnabled(p), let d = doctor else { return false }
        switch p {
        case .vercel: return d.vercelLoggedIn && d.vercelApi
        case .render: return d.renderKey
        }
    }

    private var emptyOnce: Set<Platform> = []
    /// Counts the reads of each list; only the newest one may change it, so an older, slower
    /// answer cannot overwrite a newer one.
    var loadGeneration: [Platform: Int] = [:]   // not private, like `read`: tests stage overlapping reads
    /// The same for the reload of one project ("<cli>/<id>").
    private var oneGeneration: [String: Int] = [:]
    /// Reads under way, by platform: a second call waits for the running one instead of starting
    /// another heavy `deploys … json`. `fresh` waits for it and then reads again (after a change).
    private var inflight: [Platform: (gen: Int, task: Task<Void, Never>)] = [:]
    func load(_ p: Platform, fresh: Bool = false) async {
        if let running = inflight[p] {
            await running.task.value
            if !fresh { return }
        }
        // Counted here, before any suspension: two `fresh` callers must not get the same number.
        let gen = (loadGeneration[p] ?? 0) + 1
        loadGeneration[p] = gen
        expireSnoozes()
        let task = Task { await self.read(p, gen: gen) }
        inflight[p] = (gen, task)
        await task.value
        if inflight[p]?.gen == gen { inflight[p] = nil }
    }
    /// "Reload this project": asks the git host about one row only (`<p> json --one <name>`) instead of the whole list,
    /// and replaces just that row. A whole read under way brings the row anyway, so it is left alone then.
    func reloadOne(_ item: Item) async {
        let p = item.platform
        guard inflight[p] == nil, !loading.contains(p) else { return }
        // A full read that starts meanwhile counts a new platform generation; a newer reload of this same project counts its
        // own. Reloads of other projects leave both alone, so they do not discard each other.
        let gen = loadGeneration[p] ?? 0
        let oneKey = p.cli + "/" + item.id
        let mine = (oneGeneration[oneKey] ?? 0) + 1
        oneGeneration[oneKey] = mine
        do {
            let data = try await Tool.run([p.cli, "json", "--one", item.id], timeout: 120, background: true)
            let rows = try await Task.detached(priority: .userInitiated) { try Self.decode(p, data) }.value
            // The list was read meanwhile, or the project is gone: nothing to put the row into.
            guard loadGeneration[p] == gen, oneGeneration[oneKey] == mine, let n = rows.first(where: { $0.id == item.id }), var list = items[p],
                  let at = list.firstIndex(where: { $0.id == item.id }) else { return }
            var row = n
            let o = list[at]
            row.selected = o.selected && n.releasable
            row.tickedByFix = o.tickedByFix && row.selected
            if row.repo == nil, let linked = repoLinks[Self.key(row)] { row.repo = linked }
            if Self.keepsState(old: o, fresh: n) {
                row.state = o.state; row.deployId = o.deployId; row.startedAt = o.startedAt; row.previewId = o.previewId; row.rolledBack = o.rolledBack; row.rolledBackNote = o.rolledBackNote
            }
            // Auto-deploy turned on since the last read: the same warning as after a full read.
            let again = Self.autoOnAgain(old: [o], fresh: [row]).filter { allowance($0) == nil }
            list[at] = row
            items[p] = list
            preselectMergedFixes()
            for i in again { autoBackOn(i) }
            writeSnapshot()
        } catch {
            show(Toast(text: L("\(item.name): could not be reloaded – \(error.localizedDescription)", "\(item.name): ließ sich nicht neu laden – \(error.localizedDescription)"), ok: false))
        }
    }

    func read(_ p: Platform, gen: Int) async {
        guard loadGeneration[p] == gen else { return }   // a newer read takes over
        loading.insert(p); loadError[p] = nil; let account = Accounts.active(p.cli)
        defer { if loadGeneration[p] == gen { loading.remove(p) } }
        do {
            // Big accounts (many projects, each with GitHub calls) take minutes; 120 s was too short.
            let data = try await Tool.run([p.cli, "json"], timeout: 240, background: true)
            // Switched off in Settings while this read ran: its rows must not come back.
            guard loadGeneration[p] == gen, isEnabled(p) else { return }
            let fresh: [Item]
            do { fresh = try await Task.detached(priority: .userInitiated) { try Self.decode(p, data) }.value } catch {
                Log.write("\(p.cli) json: unreadable answer (\(error)); it began: \(String(decoding: data.prefix(300), as: UTF8.self))")
                throw (error as? ToolError) ?? ToolError(message: L("Unexpected answer from deploys \(p.cli) json – details in the log.",
                                                                    "Unerwartete Antwort von deploys \(p.cli) json – Details im Log."))
            }
            // An empty answer where there were projects is more likely a hiccup than every project gone.
            // A second empty answer in a row is believed (another account, or really nothing left).
            if fresh.isEmpty, !(items[p] ?? []).isEmpty, !emptyOnce.contains(p) {
                emptyOnce.insert(p)
                let text = L("The answer was empty; showing the last list.", "Die Antwort war leer; die letzte Liste bleibt stehen.")
                Log.write("\(p.cli) json: empty answer, kept \(items[p]?.count ?? 0) items")
                lastLoadError[p] = LoadFailure(message: text, at: Date())
                say(L("\(p.rawValue): empty list", "\(p.rawValue): leere Liste"), text, ok: false)
                return
            }
            emptyOnce.remove(p); retryAttempts[p] = nil; retryTasks[p]?.cancel(); retryTasks[p] = nil
            merge(p, fresh)
            // A login that ran out since the doctor last looked shows only in the rows: ask it again for the hint.
            if fresh.contains(where: { Self.isAuthFailure($0.unknownWhy ?? "") }) { Task { await recheckDoctor() } }
            writeCache(p, data)
            let dropped = DecodeStats.take("\(p.cli) json")
            // A row that could not be read is not a removed project: its build times stay.
            if dropped == 0 { pruneDurations(p, keeping: fresh) }
            seedDurations(fresh)
            if dropped > 0, dropped != droppedRows[p] {
                show(Toast(text: L("\(p.rawValue): \(dropped) rows could not be read and are hidden – details in the log.", "\(p.rawValue): \(dropped) Zeilen waren nicht lesbar und fehlen – Details im Log."), ok: false))
            }
            droppedRows[p] = dropped
            fromCache.remove(p); loadedAt[p] = Date(); lastLoadError[p] = nil; listAccount[p] = account
            if p == .vercel { EnvChanged.shared.check(items[p] ?? []) }
            recordHistory()
            writeSnapshot()
            resumeWatches()
            Spotlight.update(allItems.filter { !isHidden($0) })
            checkStale()
            resumeFollowed()
        } catch {
            guard loadGeneration[p] == gen else { return }
            emptyOnce.remove(p)   // "empty twice" means two answers in a row
            loadError[p] = error.localizedDescription
            lastLoadError[p] = LoadFailure(message: error.localizedDescription, at: Date())
            if Self.isAuthFailure(error.localizedDescription) { Task { await recheckDoctor() } }
            else {
                scheduleRetry(p)
                // The banner says when the next try comes, so the wait is not silent.
                if let at = retryAt[p], at > Date() {
                    let next = L("Next attempt at \(uiTime(at)).", "Nächster Versuch um \(uiTime(at)).")
                    lastLoadError[p] = LoadFailure(message: error.localizedDescription + "\n" + next, at: Date())
                }
            }
        }
    }

    /// A list that failed for another reason than the login (a hiccup, a slow answer) is asked for again: after about
    /// 25 s, then twice as long each time, at most 5 times. A success or a manual refresh starts the count anew.
    private var retryAttempts: [Platform: Int] = [:]
    private var retryTasks: [Platform: Task<Void, Never>] = [:]
    private var retryAt: [Platform: Date] = [:]
    private func scheduleRetry(_ p: Platform) {
        let n = retryAttempts[p] ?? 0
        let delay = Self.retryDelay(attempt: n)
        guard delay > 0, retryTasks[p] == nil else { return }
        retryAttempts[p] = n + 1
        retryAt[p] = Date().addingTimeInterval(Double(delay))
        retryTasks[p] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // Not in the middle of a deploy: it waits for the end instead of being dropped.
            while !Task.isCancelled, self?.deploysBusy == true { try? await Task.sleep(for: .seconds(30)) }
            guard let self, !Task.isCancelled else { return }
            self.retryTasks[p] = nil
            guard self.loadError[p] != nil, self.online, self.canLoad(p) else { return }
            await self.load(p)
        }
    }

    // MARK: Network path: no rounds while offline, one at once when it is back

    private(set) var online = true
    private var pathMonitor: NWPathMonitor?
    private func startNetworkWatch() {
        guard pathMonitor == nil else { return }
        let m = NWPathMonitor(); pathMonitor = m
        m.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let was = self.online; self.online = up
                if up != was { self.networkChanged(up) }
            }
        }
        m.start(queue: DispatchQueue(label: "deploycenter.path", qos: .utility))
    }

    private var offlineSince: Date?
    private var reconnectTask: Task<Void, Never>?
    /// A VPN or Wi-Fi that flaps makes one round, 5 s after the last change. Only a real time
    /// offline (10 s) gives the failed lists a new set of retries.
    private func networkChanged(_ up: Bool) {
        reconnectTask?.cancel()
        guard up else { offlineSince = offlineSince ?? Date(); return }
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self, self.online else { return }
            self.reconnectTask = nil
            if let at = self.offlineSince, Date().timeIntervalSince(at) >= 10 { self.retryAttempts = [:] }
            self.offlineSince = nil
            self.askDoctorSoon()
            if !RefreshPause.active { await self.autoRefresh() }
            await self.recheckUnreached()
        }
    }
    var unreachedSites: [String: (Item, String)] = [:]

    /// After a load failed for its login: the doctor again, so the setup view appears. One at a
    /// time and at most every 5 minutes, since both platforms can fail at once.
    private var lastAuthDoctor = Date.distantPast
    private var authDoctorRunning = false
    private func recheckDoctor() async {
        guard !authDoctorRunning, Date().timeIntervalSince(lastAuthDoctor) > 300 else { return }
        authDoctorRunning = true; defer { authDoctorRunning = false }
        // The five minutes count from an answer: a doctor that failed is asked again.
        if await refreshDoctor(timeout: 60) { lastAuthDoctor = Date(); lastDoctor = Date() }
    }
    /// Asks the doctor again; a failure keeps the last answer and is logged.
    @discardableResult
    func refreshDoctor(timeout: TimeInterval = 120) async -> Bool {
        do { doctor = try await Tool.json(["doctor"], as: Doctor.self, timeout: timeout); doctorError = nil; return true }
        catch { Log.write("doctor: \(error.localizedDescription)"); return false }
    }

    /// A reload keeps what the person did: ticks stay, a deploy being followed keeps its state.
    /// How a deploy ended stays only while the branch is where it was; a new commit makes the row wait again.
    func merge(_ p: Platform, _ fresh: [Item]) {
        let again = Self.autoOnAgain(old: items[p] ?? [], fresh: fresh).filter { allowance($0) == nil }
        defer { for i in again { autoBackOn(i) } }
        let had = items[p] ?? []
        let old = Dictionary(had.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The first read of a run brings back the ticks of the last one.
        let fresh = had.isEmpty ? SelectionMemory.restore(fresh, remembered: SelectionMemory.load(p), byFix: SelectionMemory.byFix(p)) : fresh
        items[p] = fresh.map { n in
            var n = n
            if n.repo == nil, let linked = repoLinks[Self.key(n)] { n.repo = linked }
            if let o = old[n.id] {
                n.selected = o.selected && n.releasable
                n.tickedByFix = o.tickedByFix && n.selected
                if Self.keepsState(old: o, fresh: n) {
                    // A deploy being followed keeps what cancelling, the timer and promoting need.
                    n.state = o.state; n.deployId = o.deployId; n.startedAt = o.startedAt; n.previewId = o.previewId; n.rolledBack = o.rolledBack; n.rolledBackNote = o.rolledBackNote
                    // The host's list still shows what was live before this run: "N commits waiting" must not come back.
                    if case .done = o.state, o.previewId == nil, !o.rolledBack, let start = o.startedAt, let at = n.lastAt, at < start {
                        n.lastSha = o.lastSha; n.lastAt = o.lastAt; n.lastState = o.lastState; n.changed = o.changed
                        n.pendingCommits = o.pendingCommits; n.pendingPRs = o.pendingPRs; n.pendingList = o.pendingList; n.pendingAuthors = o.pendingAuthors
                    }
                }
            }
            return n
        }
        announcePaused(Self.newlyPaused(old: had, fresh: fresh))
        preselectMergedFixes()
    }

    /// A word and, outside observer mode, "Turn off" in the toast and the notification; one click,
    /// nothing turns off by itself.
    private func autoBackOn(_ item: Item) {
        let name = Demo.mask(item.name), key = Self.key(item)
        let title = L("Auto-deploy is on again for \(name)", "Auto-Deploy ist wieder an bei \(name)")
        let body = L("Every push builds again (costs build minutes).", "Jeder Push baut wieder (kostet Build-Minuten).")
        log(Message(date: Date(), text: title, ok: false))
        guard !observer else { Notify.post(title, body, project: item.name, listed: false); show(Toast(text: title, ok: false)); return }
        Notify.post(title, body, project: item.name, key: key, autoOn: true, listed: false)
        show(Toast(text: title, ok: false, undoLabel: L("Turn off", "Ausschalten"), undo: { [weak self] in self?.turnOffAutoDeploy(key: key) }))
    }
    /// "Turn off" from the toast or the notification, by `Store.key`.
    func turnOffAutoDeploy(key: String) {
        guard !observer, let i = item(key: key), i.auto else { return }
        Task { await turnOffAutoDeploy(i) }
    }

    nonisolated static func decode(_ p: Platform, _ data: Data) throws -> [Item] {
        switch p {
        case .vercel:
            return try decodeLossy(VercelProject.self, from: data, label: "vercel json", maxBadShare: 0.3).map { v in
                var i = v.item(id: v.name, platform: .vercel,
                       detail: v.repo.map { "\($0) · \(v.ref ?? "main")" + (v.rootDir.map { " · \($0)/" } ?? "") } ?? L("no Git repository", "kein Git-Repo"),
                       note: v.auto ? L("deploys on every push", "deployt bei jedem Push")
                           : nil,
                       link: v.domain.map { "https://\($0)" }, latestState: v.latestState)
                i.staged = v.staged; i.stagedChecks = v.stagedChecks
                i.paused = v.paused ?? false
                return i
            }
        case .render:
            return try decodeLossy(RenderService.self, from: data, label: "render json", maxBadShare: 0.3).map { r in
                // Render's lastState is its newest attempt already.
                var i = r.item(id: r.id, platform: .render,
                               detail: Self.typeName(r.type) + (r.repo.map { " · \($0) · \(r.ref ?? "main")" + (r.rootDir.map { " · \($0)/" } ?? "") } ?? ""),
                               note: r.auto ? L("deploys on every push", "deployt bei jedem Push") : nil,
                               link: r.url, latestState: r.lastState)
                i.kind = r.type
                if r.type == "cron_job" { i.changed = false; i.pendingCommits = nil; i.pendingPRs = nil; i.pendingList = nil; i.pendingAuthors = nil }   // runs the newest commit by itself
                i.paused = r.paused
                i.failReason = DeployState.startFailure(r.failReason)
                return i
            }
        }
    }

    /// Both lists and the agent status, during a deploy too; costs and triggers cost many calls: hourly.
    private var lastDoctor = Date()
    /// Something was missing (a login, the Render key): ask again, at most every 30 minutes; at once after `askDoctorSoon`
    /// (the network is back or the Mac woke: an answer from before may only have meant "offline").
    func doctorDue(now: Date = Date()) -> Bool {
        guard let d = doctor, !(d.vercelLoggedIn && d.vercelApi && d.renderKey && d.githubLoggedIn != false) else { return false }
        return now.timeIntervalSince(lastDoctor) > Timing.doctorEvery
    }
    func askDoctorSoon() { lastDoctor = .distantPast }
    /// The wake handler and the loop can both call `autoRefresh`; `loading` is set only after the
    /// doctor's await, so this flag keeps a second round from starting meanwhile.
    private var refreshInFlight = false
    func autoRefresh() async {
        guard !refreshInFlight else { return }
        refreshInFlight = true; defer { refreshInFlight = false }
        lastAutoRefresh = Date()
        if doctor == nil { await start(); return }
        if doctorDue() { lastDoctor = Date(); await refreshDoctor(timeout: 60) }
        // Both platforms load, a deploy under way too: `merge` keeps the state of an active row
        // (deploy id, timer, preview id), so the list stays current and the row is not touched.
        // A platform still being read (a slow one) is left alone; the other one is not held up by it.
        let reads = Platform.allCases.filter { canLoad($0) && !loading.contains($0) }.map { p in Task { await load(p) } }
        refreshInFlight = false
        for t in reads { await t.value }
        await loadAgentStatus()
        Task { await checkCertificatesDaily() }
        Task { await checkDomainsDaily() }
        // Costs and strays cost many calls: hourly. The status feeds are cheap: every time.
        // In Low Power Mode costs and strays wait (many calls); the status feeds stay.
        if Date().timeIntervalSince(lastExtras) > Timing.extrasEvery, !ProcessInfo.processInfo.isLowPowerModeEnabled { await loadExtras() } else { await checkProviders() }
    }

    // MARK: What is waiting on GitHub, over both platforms

    struct Waiting { var projects = 0, commits = 0, prs = 0, openPRs = 0 }
    /// A row that waits on the person: `Item.waitsOnYou` and not hidden.
    /// The tab count, "Changed only", "select changed", the summary bar, the window subtitle and the
    /// "Waiting" chip (`is:waiting`) all use this one rule.
    func isWaiting(_ i: Item) -> Bool { i.waitsOnYou && !isHidden(i) }
    var waiting: Waiting { waiting(for: Platform.allCases) }
    /// The summary as one sentence, for "Read the summary" (FEA-127).
    var spokenSummary: String {
        let all = Platform.allCases.flatMap { (items[$0] ?? []).filter { !isHidden($0) } }
        return Speech.summary(waiting: waiting.projects, failed: failedCount(), running: all.filter(\.isRunning).count, doubt: liveDoubt())
    }
    /// What waits on these platforms only (a tab), or on all of them.
    func waiting(for platforms: [Platform]) -> Waiting {
        let cacheKey = platforms.map(\.cli).joined(separator: ",")
        if let w = waitingCache[cacheKey] { return w }
        let w = countWaiting(platforms)
        waitingCache[cacheKey] = w
        return w
    }
    /// `waiting(for:)` per set of platforms, until the rows or the hidden marks change (asked for several times per redraw).
    private var waitingCache: [String: Waiting] = [:]
    /// What the menu bar counts: what waits, without the projects muted there.
    var menuWaiting: Waiting { countWaiting(Platform.allCases, skip: isMenuMuted) }
    private func countWaiting(_ platforms: [Platform], skip: (Item) -> Bool = { _ in false }) -> Waiting {
        var w = Waiting()
        let all = platforms.flatMap { items[$0] ?? [] }
        // Projects of one repo (frontend + backend) share their commits and PRs: count them once.
        // Keyed by repo and branch: staging on `develop` and production on `main` wait for different commits.
        var perRepo: [String: (commits: Int, prs: Int)] = [:]
        // What the person hid, or what the app cannot deploy, is not waiting on them.
        for i in all where isWaiting(i) && !skip(i) {
            w.projects += 1
            if let r = i.repo {
                let key = RepoGroup.key(r) + "#" + RepoGroup.branch(i.ref)
                let o = perRepo[key] ?? (0, 0)
                perRepo[key] = (max(o.commits, i.pendingCommits ?? 0), max(o.prs, i.pendingPRs ?? 0))
            } else {
                w.commits += i.pendingCommits ?? 0; w.prs += i.pendingPRs ?? 0
            }
        }
        for v in perRepo.values { w.commits += v.commits; w.prs += v.prs }
        // Open pull requests belong to a repo, and several projects can share one.
        var seen = Set<String>()
        for i in all where !isHidden(i) && !skip(i) { if let r = i.repo, let n = i.openPRs, seen.insert(RepoGroup.key(r)).inserted { w.openPRs += n } }
        return w
    }

    func selected(_ p: Platform) -> [Item] { (items[p] ?? []).filter { $0.selected } }
    func autoOn(_ p: Platform) -> [Item] { (items[p] ?? []).filter { $0.auto } }
    func changedCount(_ p: Platform) -> Int { waiting(for: [p]).projects }

    func toggle(_ p: Platform, _ id: String) {
        guard let i = items[p]?.firstIndex(where: { $0.id == id }), items[p]![i].releasable else { return }
        items[p]![i].selected.toggle()
        heldFixTicks.remove(Self.key(items[p]![i]))
    }

    func clearSelection(_ p: Platform) {
        guard var rows = items[p], rows.contains(where: \.selected) else { return }
        for i in rows.indices { rows[i].selected = false; heldFixTicks.remove(Self.key(rows[i])) }
        items[p] = rows
    }

    /// Ticks what waits (never a hidden project). `only` (row keys, `Store.key`) limits it to what
    /// the window shows, so a search or filter does not tick rows the person cannot see.
    func selectChanged(_ p: Platform, only keys: Set<String>? = nil) {
        guard var rows = items[p] else { return }
        var touched = false, held: [String] = []
        let back = try? Data(contentsOf: RolledBack.url)
        for i in rows.indices where isWaiting(rows[i]) && (keys?.contains(Self.key(rows[i])) ?? true) {
            if RolledBack.holds(back, platform: p.cli, name: rows[i].name, head: rows[i].headSha) { held.append(rows[i].name); continue }
            rows[i].selected = true; rows[i].tickedByFix = false; touched = true
        }
        if touched { items[p] = rows }
        if !held.isEmpty {
            let names = held.joined(separator: ", ")
            say(L("Left out: rolled back", "Ausgelassen: zurückgerollt"),
                L("\(names): the newest commit was rolled back. It goes out with a newer one, or tick the project and deploy it.",
                  "\(names): Der neueste Commit wurde zurückgerollt. Er geht mit einem neueren raus, oder du hakst das Projekt an und deployst es."), ok: true, silent: true)
        }
    }

    func turnOffAutoDeploy(_ p: Platform) async {
        guard !turningOff.contains(p) else { return }
        turningOff.insert(p)
        defer { turningOff.remove(p) }
        let done = busy(L("Turning off auto-deploy …", "Schalte Auto-Deploy aus …"))
        defer { done() }
        let before = autoOn(p).count
        var failure: String?
        do { _ = try await Tool.run([p.cli, "autodeploy-off", "--all"], timeout: 300) }
        catch let e as ToolError where e.timedOut { failure = L("No answer in time; it may still have run. ", "Keine Antwort in der Zeit; es kann trotzdem gelaufen sein. ") + e.localizedDescription }
        catch { failure = error.localizedDescription }
        await load(p, fresh: true)
        // After the reload, which clears loadError: the toast and the messages keep it.
        let left = autoOn(p).count
        if let failure {
            say(L("\(p.rawValue): auto-deploy not turned off everywhere", "\(p.rawValue): Auto-Deploy nicht überall ausgeschaltet"),
                L("Still on for \(left) of \(before). ", "Noch an bei \(left) von \(before). ") + failure, ok: false)
        } else {
            say(L("\(p.rawValue): auto-deploy turned off for " + plural(before - left, "project", "projects"),
                  "\(p.rawValue): Auto-Deploy bei " + plural(before - left, "Projekt", "Projekten") + " ausgeschaltet"), "", ok: true)
        }
    }

    /// Auto-deploy off for one project only (the first start's step 3).
    @discardableResult
    func turnOffAutoDeploy(_ item: Item) async -> String? {
        let done = busy(L("Turning off auto-deploy …", "Schalte Auto-Deploy aus …"))
        defer { done() }
        do {
            _ = try await Tool.run([item.platform.cli, "autodeploy-off", item.id])
            await load(item.platform, fresh: true)
            say(L("Auto-deploy is off for \(Demo.mask(item.name))", "Auto-Deploy ist aus bei \(Demo.mask(item.name))"), "", ok: true)
            return nil
        } catch {
            await load(item.platform, fresh: true)
            say(L("Auto-deploy not turned off", "Auto-Deploy nicht ausgeschaltet"), error.localizedDescription, ok: false)
            return error.localizedDescription
        }
    }

    /// Auto-deploy on again for one project, by the button in its menu (docs/IDEEN.md 44): the CLI connects
    /// the remembered repo again (Vercel) or sets Render back to "On Commit". Every push builds then, so the
    /// message says it. Only ever called from a click.
    @discardableResult
    func turnOnAutoDeploy(_ item: Item) async -> String? {
        guard !observer else { return nil }
        let done = busy(L("Turning on auto-deploy …", "Schalte Auto-Deploy ein …"))
        defer { done() }
        do {
            _ = try await Tool.run([item.platform.cli, "autodeploy-on", item.id])
            await load(item.platform, fresh: true)
            say(L("Auto-deploy is on again for \(Demo.mask(item.name))", "Auto-Deploy ist wieder an bei \(Demo.mask(item.name))"),
                L("Every push builds now (costs build minutes).", "Jeder Push baut jetzt (kostet Build-Minuten)."), ok: true)
            return nil
        } catch {
            await load(item.platform, fresh: true)
            say(L("Auto-deploy not turned on", "Auto-Deploy nicht eingeschaltet"), error.localizedDescription, ok: false)
            return error.localizedDescription
        }
    }

    /// Rows whose last deploy was cancelled by the person: not a failure in the journal or the summary.
    private var endedByCancel: Set<String> = []
    /// A deploy ended in an error; one the person cancelled is not an error (menu bar badge).
    var hasFailedDeploy: Bool {
        items.contains { p, list in
            list.contains { i in
                if case .failed = i.state { return !endedByCancel.contains("\(p.cli)/\(i.id)") && !unknownRuns.contains("\(p.cli)/\(i.id)") }
                return false
            }
        }
    }
    /// Names of rows a deploy was started for, so the result survives the row leaving the list.
    private(set) var rowNames: [String: String] = [:]
    /// Started inside a closed deploy window, with the reason given: journaled as "forced".
    private var forcedReasons: [String: String] = [:]
    /// Why a rollback by hand was started, for its journal line.
    private var rollbackReasons: [String: String] = [:]
    /// Rows whose status could not be read: shown as they are, but neither a failure in the journal nor in the badge.
    private var unknownRuns: Set<String> = []
    func set(_ p: Platform, _ id: String, _ state: RunState, countsAsLive: Bool = true, preview: Bool = false, cancelled byPerson: Bool = false, deployedSha: String? = nil) {
        let s = byPerson ? state : noteOutage(p, id, state, listed: !unknownRuns.contains("\(p.cli)/\(id)"))
        guard let i = items[p]?.firstIndex(where: { $0.id == id }) else {
            // The row is gone (project deleted, platform switched off, list reloaded): the result of a
            // deploy that just ended still goes into the journal and the messages.
            if let name = rowNames["\(p.cli)/\(id)"] {
                switch s {
                case .done: Journal.append(JournalEntry(platform: p.rawValue, name: name, result: countsAsLive ? "live" : preview ? "preview" : "rollback", seconds: nil, detail: nil))
                           say(countsAsLive ? L("\(name) is live", "\(name) ist live") : preview ? L("\(name): preview is ready", "\(name): Vorschau ist fertig")
                               : L("\(name) rolled back", "\(name) zurückgerollt"), p.rawValue, ok: true)
                case .failed(let m):
                    let unknown = unknownRuns.contains("\(p.cli)/\(id)")
                    Journal.append(JournalEntry(platform: p.rawValue, name: name, result: byPerson ? "cancelled" : unknown ? "other" : "failed", seconds: nil, detail: m))
                    say(byPerson ? L("\(name) cancelled", "\(name) abgebrochen") : unknown ? L("\(name): status unknown", "\(name): Status unbekannt")
                        : L("\(name) failed", "\(name) fehlgeschlagen"), m, ok: byPerson, key: unknown && !byPerson ? "\(p.cli)/\(id)" : nil, unknown: unknown)
                default: break
                }
            }
            return
        }
        defer { holdAwake() }
        // Changed on a copy and written back once: every write to `items` rebuilds the whole list.
        var row = items[p]![i]
        rowNames["\(p.cli)/\(id)"] = row.name
        let was = row.state
        row.state = s
        if s.isActive { unknownRuns.remove("\(p.cli)/\(id)") }
        let unknown = unknownRuns.contains("\(p.cli)/\(id)")
        if case .done = s { row.rolledBack = !countsAsLive && !preview } else { row.rolledBack = false }
        row.rolledBackNote = row.rolledBack ? uiTime(Date()) + (rollbackReasons[Self.key(row)].map { ": " + $0 } ?? "") : nil
        let runKey = "\(p.cli)/\(id)"
        if byPerson { endedByCancel.insert(runKey) } else if !s.isActive || s == .queued { endedByCancel.remove(runKey) }
        if !s.isActive { cancelWhenStarted.remove(runKey) }
        // A new start: the id of the last deploy must not be the one a cancel goes to.
        if case .starting = s { row.startedAt = Date(); row.deployId = nil }
        // Queued again: an older start time must not become this deploy's duration.
        if case .queued = s { row.startedAt = nil }
        var shipped: [ShippedPR]? = nil   // the waiting PRs this deploy took live, for the journal (Shipped.swift)
        if case .done = s, countsAsLive {
            // An older commit deployed on purpose (a chosen commit, "when CI is green") is what is
            // live; the branch head may still be waiting.
            let live = deployedSha ?? row.headSha
            let behind = deployedSha.map { d in !(row.headSha.map { $0.hasPrefix(d) || d.hasPrefix($0) } ?? true) } ?? false
            row.lastSha = live
            row.lastAt = Date(); row.lastState = p == .vercel ? "READY" : "live"
            // The newest attempt is this one now, so the row no longer counts as failed.
            row.latestState = row.lastState; row.latestSha = live
            row.latestId = row.deployId ?? row.latestId
            if behind { row.changed = true }
            else { shipped = row.pendingList; row.changed = false; row.pendingCommits = 0; row.pendingPRs = 0; row.pendingList = nil; row.pendingAuthors = nil }
        }
        items[p]![i] = row
        if was.isActive != s.isActive { scheduleSnapshot() }
        let name = row.name, rowKey = Self.key(row)
        // Only a deploy that really started has a duration; a row that never left the queue has none.
        let took = was.isActive && was != .queued ? row.startedAt.map { Date().timeIntervalSince($0) } : nil
        // The commit and deploy this row stands on, written with the entry so the history can say which.
        let entrySha = row.lastSha ?? row.headSha, entryId = row.deployId ?? row.latestId
        // A run that did not go live left `lastSha` on the old commit: name the one that was tried.
        let triedSha = { Self.readFollowed()[runKey]?.sha ?? row.headSha ?? entrySha }
        // Why a build failed, for "several projects, one cause"; a build that went live forgets it.
        if case .done = s, countsAsLive { FailureCauses.forget(project: FailureCauses.key(platform: p.cli, name: name)) }
        if case .failed(let m) = s, !byPerson, !unknown, let cause = ErrorPatterns.match(m, platform: p.cli) {
            FailureCauses.record(project: FailureCauses.key(platform: p.cli, name: name), cause: cause.id)
        }
        let trigger = runTriggers.removeValue(forKey: rowKey)
        switch s {
        case .done:
            // Not live: a finished preview keeps its id, a rollback does not.
            let r = countsAsLive ? "live" : (row.previewId != nil ? "preview" : "rollback")
            let why = countsAsLive ? forcedReasons.removeValue(forKey: rowKey) : nil
            let back = r == "rollback" ? rollbackReasons.removeValue(forKey: rowKey) : nil
            Journal.append(JournalEntry(platform: p.rawValue, name: name, result: why == nil ? r : "forced", seconds: took,
                                        detail: why.map { L("Deployed inside the deploy window: ", "Im Deploy-Fenster deployt: ") + $0 } ?? back,
                                        sha: entrySha, deployId: entryId).with(prs: shipped, repo: row.repo).started(by: trigger))
        case .failed(let m):
            // The reason for forcing it inside the deploy window stays in the entry, though the deploy failed.
            let why = forcedReasons.removeValue(forKey: rowKey)
            var detail = why.map { L("Forced inside the deploy window (\($0)): ", "Im Deploy-Fenster erzwungen (\($0)): ") + m } ?? m
            if let back = rollbackReasons.removeValue(forKey: rowKey) { detail = L("Rollback (\(back)): ", "Rollback (\(back)): ") + detail }
            if unknown { detail = L("Status unknown: ", "Status unbekannt: ") + detail }
            Journal.append(JournalEntry(platform: p.rawValue, name: name, result: byPerson ? "cancelled" : unknown ? "other" : "failed", seconds: took, detail: detail,
                                        sha: triedSha(), deployId: entryId).started(by: trigger))
        case .skipped(let m): Journal.append(JournalEntry(platform: p.rawValue, name: name, result: "skipped", seconds: took, detail: m,
                                                                            sha: triedSha(), deployId: entryId).started(by: trigger))
        default: break
        }
        // Settings → Notifications: a sound of its own per result (FEA-063), opt-in.
        let rang = UserDefaults.standard.bool(forKey: Notify.soundsKey)
        if rang {
            switch s {
            case .done: NSSound(named: "Glass")?.play()
            case .failed: NSSound(named: byPerson ? "Pop" : "Basso")?.play()
            default: break
            }
        }
        switch s {
        case .done:
            if countsAsLive { say(L("\(name) is live", "\(name) ist live"), Self.liveBody(p.rawValue, slowdown: buildSlowdownTimes(row)), ok: true, project: name, key: rowKey, row: rowKey, silent: rang) }
            else if row.previewId != nil { say(L("\(name): preview is ready", "\(name): Vorschau ist fertig"), p.rawValue, ok: true, project: name, row: rowKey, silent: rang) }
            else { say(L("\(name) rolled back", "\(name) zurückgerollt"), p.rawValue, ok: true, project: name, row: rowKey, silent: rang) }
        case .failed(let m):
            if byPerson { say(L("\(name) cancelled", "\(name) abgebrochen"), p.rawValue, ok: true, project: name, row: rowKey, silent: rang) }
            else if unknown { say(L("\(name): status unknown", "\(name): Status unbekannt"), m, ok: false, project: name, key: rowKey, row: rowKey, silent: rang, unknown: true) }
            else { say(L("\(name) failed", "\(name) fehlgeschlagen"), m, ok: false, project: name, key: rowKey, row: rowKey, silent: rang) }
        case .skipped(let m): say(L("\(name) skipped", "\(name) übersprungen"), m, ok: true, project: name, row: rowKey)
        default: break
        }
    }

    /// One toast at a time. One with "Undo" is not pushed away by the next: those wait until it is gone.
    /// Another "Undo" waits too, so its button (a rollback's Cancel, say) is never lost.
    @Published var toast: Toast? {
        didSet {
            // A hover hold belongs to the toast it was on; SwiftUI may never say the pointer left.
            if toast != oldValue { toastHeld = false; toastReleasedAt = nil }
            if toast == nil { showNext() }
        }
    }
    private var toastQueue: [Toast] = []
    private func showNext() {
        guard !toastQueue.isEmpty else { return }
        let next = toastQueue.removeFirst()
        DispatchQueue.main.async { self.show(next, logged: true) }
    }
    /// `logged`: `say` has written the line to the messages itself; any other toast leaves its trace
    /// here, so one that is pushed away by an "Undo" toast can still be read afterwards.
    func show(_ t: Toast, logged: Bool = false) {
        if !logged { log(Message(date: Date(), text: LogTools.maskSecrets(t.text), ok: t.ok)) }
        if let u = t.until, u <= Date() { toast == nil ? showNext() : (); return }
        if let cur = toast, cur.undo != nil {
            guard t.urgent else { toastQueue = Self.queued(toastQueue, t); return }
            toastQueue.insert(cur, at: 0)
        }
        toast = t
        // "Undo" gets longer to be reached; Settings → General → "Messages stay longer" for switch or voice control.
        let secs: UInt64 = (t.undo == nil ? 5 : 10) * (UserDefaults.standard.bool(forKey: "longToasts") ? 6 : 1)
        Task {
            try? await Task.sleep(nanoseconds: secs * 1_000_000_000)
            // Held (the pointer is on it): it goes 2 seconds after it is let go.
            while toastHeld, toast == t { try? await Task.sleep(nanoseconds: 500_000_000) }
            if toastReleasedAt.map({ Date().timeIntervalSince($0) < 2 }) ?? false { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            if toast == t { toast = nil }
        }
    }
    /// Set by the toast view while the pointer is on it (hover), so it can be read to the end.
    private(set) var toastHeld = false
    private var toastReleasedAt: Date?
    func holdToast(_ on: Bool) {
        toastHeld = on
        if !on { toastReleasedAt = Date() }
    }
    /// Kept in Application Support, so the bell is not empty after an update or a language switch.
    /// At most `Timing.messageLimit`, also for lines added without `say` (a rollback countdown).
    @Published var messages: [Message] = Store.readMessages() {
        didSet {
            if messages.count > Timing.messageLimit { messages = Array(messages.prefix(Timing.messageLimit)) }   // no second didSet: written below
            Self.writeMessages(messages)
        }
    }
    /// When the list of messages was last opened: failures after it are "unread" (the red number on "More").
    @Published var messagesSeenAt: Date = {
        let t = UserDefaults.standard.object(forKey: "messagesSeenAt") as? Double ?? Date().timeIntervalSince1970
        UserDefaults.standard.set(t, forKey: "messagesSeenAt") // the first start counts too, not every start anew
        return Date(timeIntervalSince1970: t)
    }()
    /// `rollBack`: production is live and broken, so the notification offers "Roll back …" (a failed
    /// build never replaced production: there it offers only the log). `row` (`Store.key`) ties the
    /// message to its row. Names scrubbed in demo mode: a Mac notification shows up in a screen recording too.
    func say(_ title: String, _ body: String, ok: Bool, project: String? = nil, key: String? = nil, row: String? = nil,
                     rollBack: Bool = false, silent: Bool = false, unknown: Bool = false, undoLabel: String? = nil, undo: (() -> Void)? = nil) {
        let all = allItems
        // Platform error texts can carry keys: masked before they reach the notification, the toast, messages.json or the journal.
        let title = LogTools.maskSecrets(Demo.scrub(title, items: all)), body = LogTools.maskSecrets(Demo.scrub(body, items: all))
        // The project ran again: a second reminder of its last failure is no longer true.
        if let key { Notify.dropEscalations(key) }
        Notify.post(title, body, project: project, key: key, failed: !ok, rollBack: rollBack, silent: silent, unknown: unknown, listed: false)
        // `unknown`: the end of the run could not be read; no task and no "Retry" for something that may be live.
        if !ok, !unknown, let key { TaskTriggers.failed(repo: item(key: key)?.repo) }
        show(Toast(text: title, ok: ok, undoLabel: undoLabel, undo: undo, project: row ?? key), logged: true)
        // With VoiceOver the toast is announced already; saying it twice would stutter.
        let spoken = UserDefaults.standard
        // Quiet hours hold the voice back like they hold the notifications.
        let hushed = Notify.quiet(hour: Calendar.current.component(.hour, from: Date()), from: spoken.integer(forKey: "quietFrom"), to: spoken.integer(forKey: "quietTo"))
        if spoken.bool(forKey: Speech.resultsKey), !NSWorkspace.shared.isVoiceOverEnabled, !hushed { Speech.say(title, priority: ok ? .low : .high) }
        log(Message(date: Date(), text: title + (body.isEmpty ? "" : " – " + body), ok: ok, project: row ?? key))
    }
    /// Newest first; `messages`' didSet keeps the limit and writes them to disk.
    func log(_ m: Message) {
        messages.insert(m, at: 0)
    }

    /// GitHub's hourly budget for the gh login; the counts need it.
    struct Budget: Decodable { let remaining: Int; let limit: Int; let reset: Double }
    @Published var githubBudget: Budget?

    // MARK: The person's own marks: pinned, hidden, a note. Kept in this Mac's preferences.

    @Published var pinned: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "pinned") ?? [])
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? []) {
        didSet {
            waitingCache = [:]
            // A project hidden now leaves Spotlight now, not with the next read.
            Spotlight.update(allItems.filter { !isHidden($0) })
        }
    }
    @Published var notes: [String: String] = (UserDefaults.standard.dictionary(forKey: "notes") as? [String: String]) ?? [:]
    nonisolated static func key(_ i: Item) -> String { "\(i.platform.cli)/\(i.id)" }
    /// Every row of every platform, in one list. Use this instead of joining `items` by hand.
    var allItems: [Item] { allItemsCache }
    /// The row with this `Store.key`, if the lists hold it.
    func item(key: String) -> Item? {
        // "<cli>/<id>": only that platform's list is searched, nothing is joined.
        guard let slash = key.firstIndex(of: "/"), let p = Platform.allCases.first(where: { $0.cli == key[..<slash] }) else { return nil }
        let id = key[key.index(after: slash)...]
        return items[p]?.first { $0.id == id }
    }
    /// Pinned here, or starred with `deploys star` (Stars.swift): the two are the same favourite.
    func isPinned(_ i: Item) -> Bool { pinned.contains(Self.key(i)) || Stars.has(i) }
    func isHidden(_ i: Item) -> Bool { hidden.contains(Self.key(i)) }
    func note(_ i: Item) -> String? { NoteExpiry.expired(Self.key(i)) ? nil : notes[Self.key(i)] }
    /// What the person marked on these projects, as lines for the deploy question: "shop: critical",
    /// "shop: note – after the release mail". Led by a blank line; empty when nothing is marked.
    func confirmMarks(_ items: [Item]) -> String {
        let lines = items.flatMap { i -> [String] in
            var l: [String] = []
            if isCritical(i) { l.append("\(Demo.mask(i.name)): " + L("marked critical", "als kritisch markiert")) }
            if let n = note(i), !n.isEmpty { l.append("\(Demo.mask(i.name)): " + L("note", "Notiz") + " – " + Demo.scrub(n, items: allItems)) }
            return l
        }
        return lines.isEmpty ? "" : "\n\n" + lines.joined(separator: "\n")
    }
    /// A colour of the person's choice per project (FEA-171), as a dot before the name. Kept on this Mac.
    nonisolated static let projectColorNames = ProjectColor.allCases.map(\.rawValue)
    @Published private(set) var projectColors: [String: String] = (UserDefaults.standard.dictionary(forKey: "projectColors") as? [String: String]) ?? [:]
    func projectColor(_ i: Item) -> String? { projectColors[Self.key(i)].flatMap { Self.projectColorNames.contains($0) ? $0 : nil } }
    /// Notes, pins and colors again from disk, after a settings import brought some.
    func loadMarks() { let m = CarriedMarks.saved(); notes = m.notes; pinned = Set(m.pinned); projectColors = m.colors }
    func setProjectColor(_ i: Item, _ name: String?) {
        projectColors[Self.key(i)] = name.flatMap { Self.projectColorNames.contains($0) ? $0 : nil }
        UserDefaults.standard.set(projectColors, forKey: "projectColors")
    }
    func togglePin(_ i: Item) {
        let on = !isPinned(i)
        if on { pinned.insert(Self.key(i)) } else { pinned.remove(Self.key(i)) }
        UserDefaults.standard.set(pinned.sorted(), forKey: "pinned")
        Stars.set(i, on: on)
    }
    func toggleHidden(_ i: Item) {
        if hidden.remove(Self.key(i)) == nil { hidden.insert(Self.key(i)); items[i.platform]?.indices.forEach { j in
            if items[i.platform]![j].id == i.id { items[i.platform]![j].selected = false } } }
        UserDefaults.standard.set(hidden.sorted(), forKey: "hidden")
    }
    /// Hide with a way back: the toast offers "Undo" for a few seconds.
    func hideWithUndo(_ i: Item) {
        if !hidden.contains(Self.key(i)) { toggleHidden(i) }
        show(Toast(text: L("\(i.name) hidden", "\(i.name) ausgeblendet"), ok: true,
                   undoLabel: L("Undo", "Rückgängig"), undo: { [weak self] in self?.unhide(Self.key(i)) }))
    }
    /// Keys hidden "until tomorrow" (Snooze.swift) and when they come back; kept on this Mac.
    private var snoozeUntil: [String: Double] = (UserDefaults.standard.dictionary(forKey: "snoozeUntil") as? [String: Double]) ?? [:]
    /// "Not today": hide with a way back, and back again at the next midnight by itself.
    func snoozeToday(_ i: Item, now: Date = Date()) {
        if !hidden.contains(Self.key(i)) { toggleHidden(i) }
        snoozeUntil[Self.key(i)] = Snooze.untilTomorrow(now: now).timeIntervalSince1970
        UserDefaults.standard.set(snoozeUntil, forKey: "snoozeUntil")
        show(Toast(text: L("\(i.name) hidden until tomorrow", "\(i.name) bis morgen ausgeblendet"), ok: true,
                   undoLabel: L("Undo", "Rückgängig"), undo: { [weak self] in self?.unhide(Self.key(i)) }))
    }
    /// Shows the projects again whose "Not today" is over. Called with every list read.
    func expireSnoozes(now: Date = Date()) {
        let due = Snooze.expired(snoozeUntil, now: now)
        guard !due.isEmpty else { return }
        for k in due { snoozeUntil[k] = nil; hidden.remove(k) }
        UserDefaults.standard.set(snoozeUntil, forKey: "snoozeUntil")
        UserDefaults.standard.set(hidden.sorted(), forKey: "hidden")
    }
    func unhide(_ key: String) {
        if snoozeUntil.removeValue(forKey: key) != nil { UserDefaults.standard.set(snoozeUntil, forKey: "snoozeUntil") }
        hidden.remove(key); UserDefaults.standard.set(hidden.sorted(), forKey: "hidden")
    }
    func setNote(_ i: Item, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t != notes[Self.key(i)] { NoteExpiry.set(Self.key(i), nil) }   // a new text stays until a date is picked
        notes[Self.key(i)] = t.isEmpty ? nil : t
        UserDefaults.standard.set(notes, forKey: "notes")
    }

    // MARK: How many PRs waited, per day (the highest count seen that day), for 30 days.

    @Published var history: [String: Int] = (UserDefaults.standard.dictionary(forKey: "waitingHistory") as? [String: Int]) ?? [:]

    /// Set by the menu bar or a `deploycenter://select` link: the window shows exactly this project.
    @Published var pendingShow: ShowRequest?
    /// A notification's "Show log" / "Roll back …": the key (Store.key) of the project, for the palette host.
    @Published var pendingLog: String?
    /// With `pendingLog`, from `deploycenter://log?…&line=N`: the line to mark when the log opens.
    var pendingLogLine: Int?
    @Published var pendingRollback: String?
    func itemNamed(key: String) -> Item? { item(key: key) }
    /// Counts up when code outside a view wants the main window in front (a notification click).
    @Published var windowRequest = 0
    /// Set by the menu bar: tick everything with changes and ask, in the window.
    @Published var pendingDeployAll = false

    // MARK: The queue: at most N builds at once, a frontend after the backend of its repo

    struct Job {
        let item: Item; var preview = false; var sha: String? = nil; var clearCache = false; var readyAt = Date.distantPast
        /// Why it goes out inside a closed deploy window; the script writes it to the journal.
        var force: String? = nil
        var trigger: DeployTrigger = .click
    }
    /// The menu bar, the palette and shortcuts say so before they hand a project on (it may pass a sheet first).
    private var armedTriggers: [String: (trigger: DeployTrigger, at: Date)] = [:]
    func arm(_ item: Item, _ trigger: DeployTrigger) { armedTriggers[Self.key(item)] = (trigger, Date()) }
    private var runTriggers: [String: String] = [:]   // what started the running deploy of each row, for its journal line
    /// What was last started for a row, so "try again" repeats that and not something else.
    enum Attempt { case deploy(Job), rollback }
    private(set) var lastAttempts: [String: Attempt] = [:]
    /// The last attempt of a row that failed in this run; nil for a failure read from the platform.
    func failedAttempt(_ i: Item) -> Attempt? {
        guard case .failed = itemNow(i)?.state else { return nil }
        return lastAttempts[Self.key(i)]
    }
    private(set) var queue: [Job] = [] { didSet { queueTextCache = [:] } }
    private(set) var running = 0, runningOn: [Platform: Int] = [:]
    private var cancelled: Set<String> = []
    /// Projects whose site is being asked by hand.
    var checkingSite: Set<String> = []
    @Published private(set) var turningOff: Set<Platform> = []
    var maxParallel: Int { let n = UserDefaults.standard.integer(forKey: "maxParallel"); return n >= 1 ? n : 3 }

    func deploySelected(_ p: Platform, preview: Bool = false, force: String? = nil) {
        deploySelected([p], preview: preview, force: force)
    }
    /// Migrations and critical names are asked for the whole run before anything is queued, so "Cancel"
    /// cannot leave one platform deploying.
    func deploySelected(_ platforms: [Platform], preview: Bool = false, force: String? = nil) {
        let ticked = { (p: Platform) in self.selected(p).filter { !self.isHidden($0) } }   // a hidden project never goes out with the others
        // A refusal keeps the ticks: nothing went out.
        guard namesTyped(platforms.flatMap(ticked), preview: preview) else { return }
        // Projects with migrations are queued first, also across platforms (MigrationOrder).
        let chosen = Dictionary(uniqueKeysWithValues: platforms.map { ($0, MigrationOrder.first(ticked($0))) })
        let order = platforms.enumerated().sorted { a, b in
            let ma = chosen[a.element]?.contains { MigrationCheck.needed($0, sha: nil) } == true
            let mb = chosen[b.element]?.contains { MigrationCheck.needed($0, sha: nil) } == true
            return ma != mb ? ma : a.offset < b.offset
        }.map(\.element)
        for p in order { queueTicked(p, chosen[p] ?? [], preview: preview, force: force) }
    }
    private func queueTicked(_ p: Platform, _ chosen: [Item], preview: Bool, force: String?) {
        let queued = enqueue(chosen.map { Job(item: $0, preview: preview, force: force) })
        // A refused start (observer mode, "may be building already") keeps its tick, so nothing is lost.
        // Rows already under way untick too: they are running, nothing is lost.
        for i in (items[p] ?? []).indices where queued.contains(Self.key(items[p]![i])) || items[p]![i].state.isActive { items[p]![i].selected = false }
    }

    /// Whether the deploy window (window.json) is closed now. Nil when the script could not say.
    func deployWindow() async -> WindowReply? {
        do { return try await Tool.json(["window", "--json"], as: WindowReply.self, timeout: 30) }
        catch {
            // The script still refuses inside a closed window; say why no question came up.
            show(Toast(text: L("The deploy window could not be checked.", "Das Deploy-Fenster konnte nicht geprüft werden."), ok: false))
            Log.write("deploy window: \(error.localizedDescription)")
            return nil
        }
    }

    /// One row. `force` (a reason) goes out inside a closed deploy window, as the footer's dialog does.
    func deployOne(_ item: Item, preview: Bool, sha: String? = nil, clearCache: Bool = false, force: String? = nil, windowChecked: Bool = false, ownerChecked: Bool = false, preflightChecked: Bool = false) {
        // A live deploy of a critical project (of any, when Settings say every one) asks Touch ID like the footer's "Go live" does. Row menu, shortcut,
        // "Again" and the palette all end here; the footer never does, so nobody is asked twice.
        if !preview, !ownerChecked, !observer, OwnerCheck.on, isCritical(item) || OwnerCheck.everyLive {
            Task { [weak self] in
                guard await OwnerCheck.confirm(L("put \(item.name) live", "\(item.name) live schalten")) else { return }
                self?.deployOne(item, preview: false, sha: sha, clearCache: clearCache, force: force, windowChecked: windowChecked, ownerChecked: true)
            }
            return
        }
        if !preview, !preflightChecked, !observer, !preflightAddresses([item]).isEmpty {
            // A second click while the address is still being asked does nothing.
            let key = Self.key(item)
            guard preflighting.insert(key).inserted else { return }
            Task { [weak self] in
                let ok = await self?.preflightOK([item]) ?? false
                self?.preflighting.remove(key)
                guard ok else { return }
                self?.deployOne(item, preview: false, sha: sha, clearCache: clearCache, force: force, windowChecked: windowChecked, ownerChecked: true, preflightChecked: true)
            }
            return
        }
        let job = Job(item: item, preview: preview, sha: sha, clearCache: clearCache, force: force)
        // A preview is never held by the deploy window. A live deploy from a row, the details or the
        // palette is: the script would refuse it anyway, so say why here instead of a failed row.
        guard !preview, !observer, force == nil, !windowChecked else {
            guard namesTyped([item], preview: preview, sha: sha) else { return }
            enqueue([job]); return
        }
        // One check per project: a second click while the first still asks the deploy window (or waits for a typed
        // name) does nothing, so the name is asked once and the first check does not clear the other's message.
        let rowKey = Self.key(item)
        guard !checkingDeploy.contains(rowKey) else { return }
        checkingDeploy.insert(rowKey)
        Task {
            defer { checkingDeploy.remove(rowKey) }
            let done = busy(L("Checking the deploy window …", "Prüfe das Deploy-Fenster …"))
            let window = await deployWindow()
            done()
            if let w = window, w.denied {
                // Asked right here: ticking the row instead would deploy the newest commit, not the chosen one.
                guard let why = ReasonPrompt.force(w.reason ?? ""), namesTyped([item], preview: preview, sha: sha) else { return }
                enqueue([Job(item: item, sha: sha, clearCache: clearCache, force: why)])
                return
            }
            // The cheap check came first: nobody types a name and then hears the window is closed.
            guard namesTyped([item], preview: preview, sha: sha) else { return }
            enqueue([job])
        }
    }
    /// Rows whose deploy-window check from `deployOne` is still running.
    private var checkingDeploy: Set<String> = []
    private var preflighting: Set<String> = []
    /// Set by the palette: one project to deploy; the window asks about the deploy window like for a row.
    @Published var pendingDeploy: Item?
    /// A notification's "Retry …": the window asks first, like the row's Deploy.
    @Published var pendingAskDeploy: Item?

    /// Seconds between the click and the first build; in this time "cancel" in the row still costs nothing.
    var undoSeconds: Int { UserDefaults.standard.object(forKey: "undoSeconds") as? Int ?? 8 }
    private(set) var batch: [(Platform, String)] = []

    /// Starts that got no answer in time, by row: they may be building anyway (see `deploy`).
    /// Kept on disk until they run out: a restart must not allow a second, paid build.
    private var unsureStarts: [String: Date] = Store.readUnsure() {
        didSet { if unsureStarts != oldValue, Self.keepsUnsure { UserDefaults.standard.set(unsureStarts.mapValues(\.timeIntervalSince1970), forKey: "unsureStarts") } }
    }
    private static let unsureWait: Double = Timing.unsureWait
    /// Only the app: the tests have no bundle and must not hold each other's rows.
    nonisolated private static let keepsUnsure = Bundle.main.bundleIdentifier != nil
    nonisolated private static func readUnsure() -> [String: Date] {
        keepsUnsure ? liveUnsure((UserDefaults.standard.dictionary(forKey: "unsureStarts") as? [String: Double]) ?? [:], now: Date()) : [:]
    }
    /// The saved starts that still hold their row.
    nonisolated static func liveUnsure(_ saved: [String: Double], now: Date) -> [String: Date] {
        saved.mapValues { Date(timeIntervalSince1970: $0) }.filter { now.timeIntervalSince($0.value) < Timing.unsureWait }
    }

    /// Observer mode: says so and is true; deploys and rollbacks then start nothing.
    func refusedAsObserver() -> Bool {
        guard observer else { return false }
        say(L("Observer mode", "Beobachter-Modus"), L("This Mac only looks. Turn it off in \(SettingsTab.team.path).", "Dieser Mac schaut nur zu. Abschalten unter \(SettingsTab.team.path)."), ok: false)
        return true
    }

    /// Queues the jobs; returns the keys (`Store.key`) of the rows that were queued.
    @discardableResult
    func enqueue(_ jobs: [Job]) -> Set<String> {
        guard !refusedAsObserver() else { return [] }
        RunMemory.store = self
        Notify.ask()
        var added = 0
        var queuedKeys: Set<String> = []
        var unsure: [(name: String, until: Date)] = []
        for j in jobs where !(itemNow(j.item)?.state.isActive ?? false) {
            if let at = unsureStarts[Self.key(j.item)], Date().timeIntervalSince(at) < Self.unsureWait {
                unsure.append((j.item.name, at.addingTimeInterval(Self.unsureWait)))
                continue
            }
            dropRollback(Self.key(j.item))
            set(j.item.platform, j.item.id, .queued)
            var j = j; j.readyAt = Date().addingTimeInterval(Double(undoSeconds))   // each job counts from its own click
            if let a = armedTriggers.removeValue(forKey: Self.key(j.item)), Date().timeIntervalSince(a.at) < DeployTrigger.armedFor { j.trigger = a.trigger }
            queue.append(j); batch.append((j.item.platform, j.item.id)); added += 1
            lastAttempts[Self.key(j.item)] = .deploy(j)
            queuedKeys.insert(Self.key(j.item))
        }
        // One message for all of them, not one each.
        if let last = unsure.map(\.until).max() {
            let names = unsure.map(\.name).joined(separator: ", "), until = uiTime(last)
            say(unsure.count == 1 ? L("\(names) may be building already", "\(names) baut vielleicht schon")
                                  : L("\(unsure.count) projects may be building already", "\(unsure.count) Projekte bauen vielleicht schon"),
                (unsure.count > 1 ? names + ". " : "") + L("The last start got no answer. Check the dashboard; a new start is possible from \(until).",
                                                           "Der letzte Start blieb ohne Antwort. Im Dashboard nachsehen; neu starten geht ab \(until)."), ok: false)
        }
        if added > 0, undoSeconds > 0 {
            let n = undoSeconds
            // More than one row: one click stops the whole run instead of one click per row.
            let keys = queuedKeys, ticked = keys.filter { item(key: $0)?.selected == true }   // read before the ticks go
            let stamps = Dictionary(queue.filter { keys.contains(Self.key($0.item)) }.map { (Self.key($0.item), $0.readyAt) }, uniquingKeysWith: { _, b in b })
            let text = added > 1 ? L("Starting \(added) deploys in \(n) s", "\(added) Deploys starten in \(n) s")
                                 : L("Starting in \(n) s", "Startet in \(n) s")
            show(Toast(text: text, ok: true,
                       undoLabel: added > 1 ? L("Cancel all", "Alle abbrechen") : L("Cancel", "Abbrechen"),
                       undo: { [weak self] in
                           guard let self else { return }
                           // Only the attempts this toast announced: a newer one of the same project stays. And only
                           // what still waits: the toast stays longer than the delay, a running build is not its to stop.
                           var stopped: Set<String> = []
                           for k in keys {
                               guard case .deploy(let j)? = self.lastAttempts[k], j.readyAt == stamps[k] else { continue }
                               if let i = self.item(key: k), i.state == .queued { self.cancel(i); stopped.insert(k) }
                           }
                           self.retick(ticked.filter { stopped.contains($0) })
                       }, until: Date().addingTimeInterval(Double(n)), urgent: true))
            Task { try? await Task.sleep(nanoseconds: UInt64(n) * 1_000_000_000 + 300_000_000); pump() }
        }
        pump()
        return queuedKeys
    }

    /// Stops everything that is queued or building.
    func cancelAll() {
        // The queue goes first and as one: cancelling row by row would start the next one in between.
        let waiting = queue
        queue.removeAll()
        for j in waiting { set(j.item.platform, j.item.id, .idle, cancelled: true) }
        // An observer's own queue is emptied all the same; builds on the hosts are not this Mac's to stop.
        defer { pump() }
        guard !refusedAsObserver() else { return }
        let gone = Set(waiting.map { Self.key($0.item) })
        for i in allItems where i.state.isActive && !gone.contains(Self.key(i)) { cancel(i) }
    }

    private func summarize() {
        defer { batch = [] }
        guard batch.count >= 2 else { return }
        let known = batch.filter { (p, id) in !unknownRuns.contains("\(p.cli)/\(id)") }, unknown = batch.count - known.count
        let states = known.compactMap { (p, id) in items[p]?.first(where: { $0.id == id }).map { ($0.state, endedByCancel.contains("\(p.cli)/\(id)"), { () -> Bool in if case .deploy(let j)? = lastAttempts["\(p.cli)/\(id)"] { return j.preview } else { return false } }()) } }
        let previews = states.filter { if case .done = $0.0 { return $0.2 } else { return false } }.count
        let r = Self.summary(states.filter { if case .done = $0.0 { return !$0.2 } else { return true } }.map { ($0.0, $0.1) }, unknown: unknown, previews: previews)
        // The ones that failed (not stopped by the person) are named, and one click starts them again.
        let failedNow = known.compactMap { (p, id) in
            items[p]?.first(where: { $0.id == id }).flatMap { i -> Item? in
                if case .failed = i.state, !endedByCancel.contains("\(p.cli)/\(id)") { return i } else { return nil }
            }
        }
        // Taken now: by the click of "try again" another attempt may have replaced them.
        let jobs = failedNow.compactMap { i -> Job? in if case .deploy(let j)? = lastAttempts[Self.key(i)] { return j } else { return nil } }
        if failedNow.isEmpty {
            say(r.title, L("Deploy run finished", "Deploy-Lauf beendet"), ok: r.ok)
        } else {
            let names = failedNow.map(\.name).sorted().joined(separator: ", ")
            say(r.title, L("Failed: ", "Fehlgeschlagen: ") + names, ok: r.ok,
                undoLabel: observer ? nil : L("Try the failed again", "Fehlgeschlagene nochmal"),
                undo: observer ? nil : { [weak self] in self?.retry(jobs) })
        }
    }
    /// The same runs again: a preview stays a preview; commit, cache and reason are kept.
    func retry(_ jobs: [Job]) {
        let live = jobs.filter { !$0.preview }.map(\.item)
        Task {
            guard await OwnerCheck.confirmLive(live.count, critical: live.contains(where: isCritical)) else { return }
            for j in jobs { deployOne(j.item, preview: j.preview, sha: j.sha, clearCache: j.clearCache, force: j.force) }
        }
    }

    func itemNow(_ i: Item) -> Item? { items[i.platform]?.first { $0.id == i.id } }
    private func clearPreview(_ i: Item) {
        if let k = items[i.platform]?.firstIndex(where: { $0.id == i.id }) { items[i.platform]![k].previewId = nil }
    }

    private func pump() {
        while running < maxParallel, let k = queue.firstIndex(where: { $0.readyAt <= Date() && waitsFor($0) == nil && runningOn[$0.item.platform, default: 0] < PlatformLimit.of($0.item.platform) }) {
            let job = queue.remove(at: k)
            running += 1; runningOn[job.item.platform, default: 0] += 1
            Task { defer { running -= 1; runningOn[job.item.platform, default: 0] -= 1; pump() }; await deploy(job) }
        }
        // A frontend whose backend failed in this batch does not go out alone.
        for job in queue {
            let backend = waitsFor(job)
            if case .failed? = backend.flatMap({ itemNow($0)?.state }) {
                queue.removeAll { Self.key($0.item) == Self.key(job.item) }
                // The person stopped the backend: the frontend simply does not go, it did not fail.
                if let b = backend, endedByCancel.contains(Self.key(b)) { set(job.item.platform, job.item.id, .idle); continue }
                // Never started: skipped, not a failed build in the journal.
                set(job.item.platform, job.item.id, .skipped(L("Not started: the backend of the same repo failed",
                                                             "Nicht gestartet: das Backend desselben Repos ist fehlgeschlagen")))
            }
        }
        if queue.isEmpty && running == 0 {
            queueBatch = []
            // Only what went out or failed needs a new read; a run that was only cancelled does not.
            let ran = Set(batch.filter { (p, id) in
                switch items[p]?.first(where: { $0.id == id })?.state {
                case .done?, nil: return true
                case .failed?: return !endedByCancel.contains("\(p.cli)/\(id)")
                default: return false
                }
            }.map { $0.0 })
            let jobs = batch.compactMap { (p, id) -> Job? in if case .deploy(let j)? = lastAttempts["\(p.cli)/\(id)"] { return j } else { return nil } }
            if !jobs.isEmpty { RunMemory.last = jobs }
            summarize()
            // The row says "current" from what the app remembers; read what GitHub says now. `fresh`
            // waits for a read under way and reads again, so this is never dropped.
            if !ran.isEmpty {
                Task {
                    for p in Platform.allCases where ran.contains(p) && canLoad(p) { await load(p, fresh: true) }
                    await loadAgentStatus()
                    sayIfAllLive(jobs)
                }
            }
        }
        holdAwake()
    }

    /// The Render service of the same repo that a Vercel frontend waits for (QueueBlock).
    private func waitsFor(_ job: Job) -> Item? {
        QueueBlock.backend(for: job.item, preview: job.preview, renders: items[.render] ?? [], queued: Set(queue.map { Self.key($0.item) }), batch: queueBatch,
                           first: QueueFirst.item(for: job.item, in: allItems))
    }
    /// "Deploy this one first": to the head of the line. Only queued rows move; nothing new starts.
    func bringForward(_ i: Item) {
        guard let k = queue.firstIndex(where: { Self.key($0.item) == Self.key(i) }), k > 0 else { return }
        queue.insert(queue.remove(at: k), at: 0)
        objectWillChange.send()
    }
    /// The backend a queued row waits for, for its "Show … first" link.
    func blocker(_ i: Item) -> Item? { queue.first { Self.key($0.item) == Self.key(i) }.flatMap(waitsFor) }
    /// Render services started in the current run of the queue, so an old failure does not hold a frontend.
    private var queueBatch: Set<String> = [] { didSet { queueTextCache = [:] } }

    func cancel(_ item: Item) {
        if let k = queue.firstIndex(where: { Self.key($0.item) == Self.key(item) }) {
            queue.remove(at: k); set(item.platform, item.id, .idle, cancelled: true); pump(); return
        }
        // The single "Cancel" buttons (menu bar, row, detail) end here: an observer stops nothing on a host.
        guard !refusedAsObserver() else { return }
        // `vercel rollback` moves production at once: there is no deploy that could be cancelled.
        if vercelRollbacks.contains(Self.key(item)) {
            show(Toast(text: L("A Vercel rollback or promote of \(item.name) cannot be cancelled", "Ein Vercel-Rollback oder Live-Schalten von \(item.name) lässt sich nicht abbrechen"), ok: false))
            return
        }
        guard let id = itemNow(item)?.deployId else {
            // No id to cancel yet: remembered, and done as soon as the start answers.
            if itemNow(item)?.state == .starting {
                cancelWhenStarted.insert(Self.key(item))
                show(Toast(text: L("\(item.name) is cancelled as soon as it has started", "\(item.name) wird abgebrochen, sobald er gestartet ist"), ok: true))
            } else {
                show(Toast(text: L("\(item.name) is still starting – try again in a moment", "\(item.name) startet noch – gleich nochmal versuchen"), ok: false))
            }
            return
        }
        guard !cancelled.contains(Self.key(item)) else { return }
        // Following goes on until the platform says the deploy ended, so the row can never be
        // left "running" when the cancel fails or comes too late.
        cancelled.insert(Self.key(item))
        let before = itemNow(item)?.state
        // One text for setting and comparing, so a reworded label cannot break the way back.
        let cancelling = L("cancelling", "wird abgebrochen")
        set(item.platform, item.id, .running(cancelling))
        Task {
            // `deploys <platform> cancel`: Vercel takes the deploy id alone, the others the project and the deploy.
            let args = item.platform == .vercel ? ["vercel", "cancel", id, "--yes"] : [item.platform.cli, "cancel", item.id, id, "--yes"]
            do { _ = try await Tool.run(args) }
            catch {
                cancelled.remove(Self.key(item))
                if let before, itemNow(item)?.state == .running(cancelling) { set(item.platform, item.id, before) }
                say(L("Could not cancel \(item.name)", "\(item.name) ließ sich nicht abbrechen"), error.localizedDescription, ok: false, project: Self.key(item))
            }
        }
    }

    /// Vercel rollbacks and promotes under way (production moves at once: they cannot be cancelled).
    var vercelRollbacks: Set<String> = []
    /// Rows (`Store.key`) to cancel once their start has answered.
    private var cancelWhenStarted: Set<String> = []
    private func cancelIfAsked(_ item: Item) {
        if cancelWhenStarted.remove(Self.key(item)) != nil, let row = itemNow(item) { cancel(row) }
    }

    // The daily reminder and the summaries are in StoreReminders.swift.
    var summaryBlockedUntil = Date.distantPast

    // MARK: How long a build usually takes, per project (the last five)

    /// Read once; every row asks for it on each redraw.
    private lazy var durationsCache: [String: [Double]] = (UserDefaults.standard.dictionary(forKey: "durations") as? [String: [Double]]) ?? [:]
    var durations: [String: [Double]] {   // seeded from the history in StoreHistory.swift
        get { durationsCache }
        set { durationsCache = newValue; queueTextCache = [:]; UserDefaults.standard.set(newValue, forKey: "durations") }
    }
    /// How much longer (percent) the newest build took than the usual one before it; nil below 40 % or a minute.
    func buildSlowdown(_ i: Item) -> Int? { Self.slowdown(durations[Self.key(i)] ?? []) }
    func buildSlowdownTimes(_ i: Item) -> (last: Int, usual: Int)? { Self.slowdownTimes(durations[Self.key(i)] ?? []) }
    func usualMinutes(_ i: Item) -> Int? {
        guard let d = durations[Self.key(i)], !d.isEmpty else { return nil }
        return Self.median(d).map { max(1, Int(($0 / 60).rounded())) }   // one hung build does not skew it
    }
    /// Build times of projects no longer in a (non-empty) list go. Notes, pins, hidden marks and
    /// health paths are the person's own and stay.
    private func pruneDurations(_ p: Platform, keeping fresh: [Item]) {
        guard !fresh.isEmpty else { return }
        let keep = Set(fresh.map(Self.key)), prefix = "\(p.cli)/"
        let gone = durations.keys.filter { $0.hasPrefix(prefix) && !keep.contains($0) }
        guard !gone.isEmpty else { return }
        var all = durations; gone.forEach { all[$0] = nil }; durations = all
    }
    private func recordDuration(_ i: Item) {
        guard let start = itemNow(i)?.startedAt else { return }
        if case .deploy(let j)? = lastAttempts[Self.key(i)], j.clearCache { return }   // a build without cache is not the usual time
        var all = durations; var d = all[Self.key(i)] ?? []
        d.append(Date().timeIntervalSince(start)); all[Self.key(i)] = Array(d.suffix(5)); durations = all
    }

    /// After a rollback production is older than the branch: the project has changes again.
    private func markBehind(_ p: Platform, _ id: String) {
        guard let i = items[p]?.firstIndex(where: { $0.id == id }) else { return }
        items[p]![i].changed = true; items[p]![i].lastSha = nil
        items[p]![i].lastAt = Date()
    }

    /// Production back to what was live before.
    /// A rollback by hand: with the owner check on (Settings), Touch ID or the password first.
    func rollback(_ item: Item) {
        guard !refusedAsObserver() else { return }
        // A Task: the question must not open while the dialog that asked for the rollback is still closing.
        Task {
            guard let why = ReasonPrompt.rollback(Demo.mask(item.name)) else { return }
            if OwnerCheck.on { guard await OwnerCheck.confirm(L("roll back \(item.name)", "\(item.name) zurückrollen")) else { return } }
            rollbackNow(item, why: why)
        }
    }
    /// The rollback itself; the automatic one after a failed check does not wait for a person.
    func rollbackNow(_ asked: Item, why: String? = nil) {
        guard !refusedAsObserver() else { return }
        // The row as it is now: the one asked with may be minutes old (a countdown, a dialog).
        guard let item = itemNow(asked) else {
            say(L("\(asked.name) not rolled back", "\(asked.name) nicht zurückgerollt"), L("The project is no longer in the list.", "Das Projekt steht nicht mehr in der Liste."), ok: false)
            return
        }
        // Like `enqueue`: a rollback does not overwrite a deploy that waits or runs for the same project.
        if itemNow(item)?.state.isActive ?? false {
            say(L("\(item.name) is busy", "\(item.name) ist beschäftigt"),
                L("A deploy of this project waits or runs. Cancel it or wait until it is done, then roll back.",
                  "Ein Deploy dieses Projekts wartet oder läuft. Abbrechen oder abwarten, dann zurückrollen."), ok: false)
            return
        }
        Notify.ask()
        if let at = unsureStarts[Self.key(item)], Date().timeIntervalSince(at) < Self.unsureWait {
            say(L("\(item.name) may be busy already", "\(item.name) ist vielleicht schon beschäftigt"),
                L("The last start got no answer. Check the dashboard first.", "Der letzte Start blieb ohne Antwort. Erst im Dashboard nachsehen."), ok: false)
            return
        }
        clearPreview(item)
        // The claim is visible before the Task suspends: an `enqueue` in between sees an active row and skips it.
        let p = item.platform
        set(p, item.id, .starting)
        cancelWhenStarted.remove(Self.key(item))
        lastAttempts[Self.key(item)] = .rollback
        rollbackReasons[Self.key(item)] = why
        if p == .vercel { vercelRollbacks.insert(Self.key(item)) }
        Task {
            defer { vercelRollbacks.remove(Self.key(item)) }
            do {
                let r = try await Tool.json([p.cli, "rollback", item.id, "--yes"], as: Started.self, timeout: 300)
                unsureStarts[Self.key(item)] = nil
                if p == .vercel {
                    rollbackReasons[Self.key(item)] = Self.rollbackNote(rollbackReasons[Self.key(item)], to: r.id)   // the journal names the target
                    set(p, item.id, .done(item.link), countsAsLive: false); markBehind(p, item.id)
                    // The rolled-back production is checked like a Render rollback is (never rolled back again).
                    if let l = item.link { Task { await checkSite(item, Self.checkLinks(l, healthPaths(item)), mayRollBack: false) } }
                }
                else {
                    // Kept, so the rollback can be cancelled like a deploy.
                    if let k = items[p]?.firstIndex(where: { $0.id == item.id }) { items[p]![k].deployId = r.id }
                    set(p, item.id, .running(L("rolling back", "rollt zurück")))
                    cancelIfAsked(item)
                    try await follow(item, deployId: r.id, url: item.link, rolledBack: true)
                }
            } catch let e as ToolError where e.timedOut {
                unsureStarts[Self.key(item)] = Date()
                unknownRuns.insert(Self.key(item))
                set(p, item.id, .failed(L("No answer from the rollback – it may have happened anyway. Check the dashboard.",
                                          "Keine Antwort beim Zurückrollen – es ist vielleicht trotzdem passiert. Im Dashboard nachsehen.")))
            } catch { set(p, item.id, .failed(error.localizedDescription)) }
        }
    }

    private func deploy(_ job: Job) async {
        let item = job.item, p = item.platform
        guard Self.safeArg(item.id) else { set(p, item.id, .failed(L("Not started: the name starts with \"-\"", "Nicht gestartet: der Name beginnt mit \"-\""))); return }
        queueBatch.insert(item.id)
        rollbackReasons[Self.key(item)] = nil
        runTriggers[Self.key(item)] = job.trigger.rawValue
        set(p, item.id, .starting)
        cancelled.remove(Self.key(item)); cancelWhenStarted.remove(Self.key(item))
        clearPreview(item)   // an older preview must not be promoted over what this deploy brings
        do {
            let sha = job.sha
            var args = [p.cli, "deploy-json", item.id]
            if job.preview { args.append("--preview") }
            if let sha { args += ["--sha", sha] }
            if job.clearCache { args.append("--clear-cache") }
            if let why = job.force { args += ["--force", why] }
            // The script leaves the journal to the app (DEPLOYS_CALLER=app): the end is written "forced".
            forcedReasons[Self.key(item)] = job.preview ? nil : job.force
            // Longer than a list read: a start that times out may have started anyway.
            let started = try await Tool.json(args, as: Started.self, timeout: 300)
            unsureStarts[Self.key(item)] = nil
            if let k = items[p]?.firstIndex(where: { $0.id == item.id }) { items[p]![k].deployId = started.id }
            set(p, item.id, .running(started.state ?? L("started", "gestartet")))
            cancelIfAsked(item)
            try await follow(item, deployId: started.id, url: started.url, preview: job.preview, sha: sha)
        } catch let e as ToolError where e.timedOut {
            // No answer is not "not started": a second click right away could pay for two builds.
            // A fresh list says whether a build is under way; the wait below holds either way.
            unsureStarts[Self.key(item)] = Date()
            await load(p, fresh: true)
            unknownRuns.insert(Self.key(item))   // not a failure: no journal "failed", no task for a build that may run
            set(p, item.id, .failed(itemNow(item)?.building == true
                ? L("No answer from the start, but a build is running – check the dashboard.",
                    "Keine Antwort beim Start, aber ein Build läuft – im Dashboard nachsehen.")
                : L("No answer from the start – it may be building anyway. Check the dashboard before starting again.",
                    "Keine Antwort beim Start – er baut vielleicht trotzdem. Vor einem neuen Start im Dashboard nachsehen.")))
        } catch {
            set(p, item.id, .failed(error.localizedDescription))
        }
        // pump() runs once this returns (see pump), not here as well.
    }

    /// Between two status questions; tests make it short. nil: the pace of `pollSeconds`.
    nonisolated(unsafe) static var pollNanos: UInt64?
    /// When following says "no result" (40 minutes) and gives up (12 hours); tests make them short.
    nonisolated(unsafe) static var followLimits: (overdue: Duration, deadline: Duration) = (Timing.followOverdue, Timing.followDeadline)

    /// Shown when a build has no result after 40 minutes: still active, so no second build can start.
    nonisolated static var overdueState: RunState { .running(L("no result after 40 min – still asking, check the dashboard",
                                                             "nach 40 Min. kein Ergebnis – fragt weiter, im Dashboard nachsehen")) }
    /// Asks until the deploy is live or failed; after 40 minutes every 30 seconds, still "running"
    /// (a build may take longer, and a free button would pay for a second one), for 12 hours at most.
    /// `resumed`: picked up after a restart. It may have gone live long ago and something else may
    /// be live now, so it never rolls back and its time is not a build time.
    private func follow(_ item: Item, deployId: String, url: String?, preview: Bool = false, rolledBack: Bool = false, sha: String? = nil, resumed: Bool = false) async throws {
        let p = item.platform
        remember(Followed(platform: p.cli, id: item.id, deployId: deployId,
                          startedAt: (itemNow(item)?.startedAt ?? Date()).timeIntervalSince1970, preview: preview, rolledBack: rolledBack, sha: sha))
        defer { cancelled.remove(Self.key(item)); forget(p, item.id) }   // however it ended, a later deploy can be cancelled again
        var misses = 0
        var firstMiss: SuspendingClock.Instant?
        // A deadline, not a count of rounds: slow status answers must not stretch 40 minutes to hours.
        // On the suspending clock, which stands still while the Mac sleeps: a lid closed for an hour
        // must not turn a deploy that went live meanwhile into "no result".
        let clock = SuspendingClock()
        let start = clock.now, overdue = start.advanced(by: Self.followLimits.overdue), deadline = start.advanced(by: Self.followLimits.deadline)
        var toldOverdue = false
        let usual = usualMinutes(item)
        while clock.now < deadline {
            if let n = Self.pollNanos { try await Task.sleep(nanoseconds: n) }
            else {
                let elapsed = start.duration(to: clock.now).components.seconds
                var wait = clock.now < overdue ? Self.pollSeconds(elapsed: TimeInterval(elapsed), usualMinutes: usual) : 30
                if screensAsleep { wait = max(wait, 30) }   // nobody looks
                // Five answers in a row missing: no use asking every 6 s; 30 s, then a minute (the login or the network is gone).
                wait = Self.backoffSeconds(base: wait, misses: misses)
                try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
            }
            if !toldOverdue, clock.now >= overdue, !cancelled.contains(Self.key(item)) {
                toldOverdue = true
                set(p, item.id, Self.overdueState)
                say(L("\(item.name) has no result after 40 minutes", "\(item.name) hat nach 40 Minuten kein Ergebnis"),
                    L("Still asking. Check the dashboard; the deploy button stays locked until it ends.",
                      "Fragt weiter. Im Dashboard nachsehen; der Deploy-Knopf bleibt gesperrt, bis er endet."), ok: false)
            }
            if !online { continue }   // no network: asking only starts processes that fail
            let answer = await status(item, deployId)
            guard let s = answer.reply else {
                // Network or login gone: say so instead of spinning for 40 minutes without a word.
                misses += 1
                firstMiss = firstMiss ?? clock.now
                if let e = answer.error, Self.isAuthFailure(e.localizedDescription) { Task { await recheckDoctor() } }
                if misses >= 5 {
                    let why = answer.error.map { Tool.shorten(LogTools.maskSecrets($0.localizedDescription)) }
                    set(p, item.id, .running(L("status unavailable, retrying", "Status nicht abrufbar, neuer Versuch") + (why.map { " (\($0))" } ?? "")))
                }
                // About 20 minutes of nothing (deleted deploy, lost login): stop holding the row; a start right away stays held.
                if let f = firstMiss, f.duration(to: clock.now) >= .seconds(20 * 60) {
                    unsureStarts[Self.key(item)] = Date()
                    unknownRuns.insert(Self.key(item))
                    set(p, item.id, .failed(Self.unknownEndNotAvailable))
                    return
                }
                continue
            }
            misses = 0; firstMiss = nil
            if ended(item, s, deployId: deployId, url: url, preview: preview, rolledBack: rolledBack, sha: sha, resumed: resumed, overdue: toldOverdue) { return }
        }
        // One last question before giving up: the last round may have been long ago.
        if let s = await status(item, deployId).reply, ended(item, s, deployId: deployId, url: url, preview: preview, rolledBack: rolledBack, sha: sha, resumed: resumed, overdue: true) { return }
        // Still no end after 12 hours: the button frees, but a start right away is held (see enqueue).
        unsureStarts[Self.key(item)] = Date()
        unknownRuns.insert(Self.key(item))
        set(p, item.id, .failed(Self.unknownEndTooLong))
    }

    /// The answer, or why there was none (an expired login is told apart from a network that is down).
    private func status(_ item: Item, _ deployId: String) async -> (reply: StatusReply?, error: Error?) {
        // `deploys <platform> status` (JSON for the app); never another platform's command.
        let args = item.platform == .vercel ? ["vercel", "status", deployId] : [item.platform.cli, "status", item.id, deployId]
        do {
            var r = try await Tool.json(args, as: StatusReply.self, timeout: 60)
            // Vercel moves the domains a moment after READY: "STAGED" is asked again for about 30 s before it counts.
            for _ in 0..<5 where r.state == "STAGED" { try await Task.sleep(nanoseconds: Self.pollNanos ?? 6_000_000_000); r = try await Tool.json(args, as: StatusReply.self, timeout: 60) }
            return (r, nil)
        } catch { return (nil, error) }
    }

    /// One status answer applied to the row; true when the deploy ended.
    private func ended(_ item: Item, _ s: StatusReply, deployId: String, url: String?, preview: Bool, rolledBack: Bool, sha: String?, resumed: Bool = false, overdue: Bool = false) -> Bool {
        let p = item.platform
        let state = (s.state ?? "").lowercased()
        let word = DeployWord(state)
        if word == .canceled, cancelled.remove(Self.key(item)) != nil {
            set(p, item.id, .failed(L("Cancelled", "Abgebrochen")), cancelled: true); return true
        }
        switch (p, word) {
        case (.vercel, .ready) where s.checks != nil && !preview:
            // Deployment Checks hold the domain: the site still serves the build before.
            if s.checks == "pending" {
                if !cancelled.contains(Self.key(item)) { set(p, item.id, .running(L("waiting for checks", "wartet auf Checks"))) }
                return false
            }
            set(p, item.id, .skipped(L("Built, but not live: a deployment check failed", "Gebaut, aber nicht live: ein Deployment Check ist fehlgeschlagen")))
            Task { await load(p, fresh: true) }
            return true
        case (.vercel, .ready), (.render, .live):
            if preview {
                if let k = items[p]?.firstIndex(where: { $0.id == item.id }) { items[p]![k].previewId = deployId }
                set(p, item.id, .done(s.url ?? url), countsAsLive: false, preview: true)
                if let l = s.url ?? url, !resumed { Task { await checkPreview(item, l) } }
            } else {
                if rolledBack {
                    set(p, item.id, .done(item.link), countsAsLive: false); markBehind(p, item.id)
                } else {
                    if !resumed { recordDuration(item) }
                    set(p, item.id, .done(p == .vercel ? (item.link ?? s.url ?? url) : item.link), deployedSha: sha)
                }
                if let l = item.link { Task { await checkSite(item, Self.checkLinks(l, healthPaths(item)), mayRollBack: !rolledBack && !resumed) } }
            }
            return true
        case (.render, .succeeded):
            // A cron job or a one-off run ended well: like "live", without a site to ask.
            if rolledBack { set(p, item.id, .done(nil), countsAsLive: false); markBehind(p, item.id) }
            else { if !resumed { recordDuration(item) }; set(p, item.id, .done(nil), deployedSha: sha) }
            return true
        case (.vercel, .canceled):
            // Usually the project's "Ignored Build Step" decided nothing changed.
            set(p, item.id, .skipped(L("Skipped or canceled by Vercel (Ignored Build Step?)",
                                      "Von Vercel übersprungen oder abgebrochen (Ignored Build Step?)"))); return true
        case (.vercel, .staged):   // built, production still serves the old one: the row offers Promote
            if let k = items[p]?.firstIndex(where: { $0.id == item.id }) { items[p]![k].staged = deployId }
            set(p, item.id, .failed(L("Built, not live. Put it live with \"Promote …\".", "Gebaut, nicht live. Mit „Live schalten …“ live stellen."))); return true
        case (.vercel, .blocked):
            // Vercel refuses to build it (often: the commit author is not on the team); nothing follows.
            set(p, item.id, .failed(L("Blocked by Vercel. Does the commit email have access to the team?", "Von Vercel blockiert. Hat die Commit-E-Mail Zugang zum Team?") + (s.error.map { " " + $0 } ?? ""))); return true
        case (.render, .canceled), (.render, .deactivated):
            // Render replaces a deploy when a newer one comes: no failure (providers/render.sh says the same).
            set(p, item.id, .skipped(L("Replaced by a newer deploy or cancelled on Render",
                                      "Von einem neueren Deploy ersetzt oder auf Render abgebrochen"))); return true
        case (.vercel, .error), (.render, .buildFailed), (.render, .updateFailed), (.render, .preDeployFailed):
            set(p, item.id, .failed(s.error ?? Row.stateText(state))); return true
        default:
            if !Self.knownStates.contains(state), Self.loggedStates.insert(state).inserted {
                Log.write("\(p.cli) status: unknown state \"\(state)\" for \(item.name), shown as it is")
            }
            if !cancelled.contains(Self.key(item)) { set(p, item.id, overdue ? Self.overdueState : .running(Self.stateName(state))) }
            return false
        }
    }

    /// Paths to ask after going live instead of the front page (/health), per project, comma-separated
    /// (FEA-090; one path as before). Kept on this Mac.
    private lazy var healthPathTexts: [String: String] = (UserDefaults.standard.dictionary(forKey: "healthPaths") as? [String: String]) ?? [:]
    /// As typed back into the field: "/health, /api/ping".
    func healthPath(_ i: Item) -> String { healthPaths(i).joined(separator: ", ") }
    func healthPaths(_ i: Item) -> [String] { Self.cleanPaths(healthPathTexts[Self.key(i)] ?? "") }
    func setHealthPath(_ i: Item, _ path: String) {
        let paths = Self.cleanPaths(path)
        healthPathTexts[Self.key(i)] = paths.isEmpty ? nil : paths.joined(separator: ",")
        UserDefaults.standard.set(healthPathTexts, forKey: "healthPaths")
    }
    // The check after going live, the certificate and the watch are in StoreSiteCheck.swift.
    /// A text the page must contain after going live (FEA-091), per project; checked on the front
    /// page once every path answered. Missing text warns, it never rolls back: a changed wording is not an outage.
    lazy var siteTexts: [String: String] = (UserDefaults.standard.dictionary(forKey: "siteTexts") as? [String: String]) ?? [:]
    /// The last status code of each checked address. Kept over a restart, so a page that turns 401/403 is still noticed.
    var lastCodes: [String: Int] = (UserDefaults.standard.dictionary(forKey: "lastCodes") as? [String: Int]) ?? [:] {
        didSet { UserDefaults.standard.set(lastCodes, forKey: "lastCodes") }
    }
    /// Seconds the site took to answer after the last two deploys, per project (this run only).
    @Published var responseTimes: [String: [TimeInterval]] = [:]
    var watches: [String: Task<Void, Never>] = [:]
    var siteRounds = SiteRounds()   // StoreSiteRounds.swift

    // MARK: Roll back by itself when the check after going live fails (opt-in per project, in the details)

    @Published private(set) var autoRollback: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "autoRollback") ?? [])
    func rollsBack(_ i: Item) -> Bool { autoRollback.contains(Self.key(i)) }
    func setRollsBack(_ i: Item, _ on: Bool) {
        if on { autoRollback.insert(Self.key(i)) } else { autoRollback.remove(Self.key(i)) }
        UserDefaults.standard.set(autoRollback.sorted(), forKey: "autoRollback")
    }
    var rollbackCountdowns: [String: Task<Void, Never>] = [:]

    var healthPathCount: Int { healthPathTexts.values.filter { !Self.cleanPaths($0).isEmpty }.count }
    /// Settings → Projects: one kind of mark off for every project (the dialog asked first).
    func clearMarks(_ m: ProjectMarks) {
        let d = UserDefaults.standard
        switch m {
        case .pinned: pinned = []; d.set([String](), forKey: "pinned")
        case .notes: notes = [:]; d.set([String: String](), forKey: "notes")
        case .checkPaths: healthPathTexts = [:]; d.set([String: String](), forKey: "healthPaths")
        case .autoRollback: autoRollback = []; d.set([String](), forKey: "autoRollback")
        case .ignoredTriggers: break   // an @AppStorage string of the window, cleared by Settings itself
        }
    }
    // The rollback countdown (opt-in per project) is in StoreReminders.swift.

    /// While deploys are queued or building: no App Nap (it stretches the status naps, "live" would come
    /// minutes late) and no idle sleep (the queue would stop in the middle). Ends with the last deploy.
    private var awake: NSObjectProtocol?
    func holdAwake() {
        // The rollback countdown too: a nap would stretch it.
        let busy = deploysBusy || !rollbackCountdowns.isEmpty
        if busy, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                          reason: "Deploys are running")
        } else if !busy, let a = awake {
            ProcessInfo.processInfo.endActivity(a); awake = nil
        }
    }
    private static var loggedStates: Set<String> = []   // states DeployState does not know, logged once
}
