// Deploy Center — The state of the app: lists, deploys and their queue, costs, the person's marks.

import SwiftUI
import AppKit
import Network

// MARK: - Model

@MainActor
final class Store: ObservableObject {
    @Published var items: [Platform: [Item]] = [.vercel: [], .render: []] {
        didSet {
            waitingCache = [:]; queueTextCache = [:]; allItemsCache = Platform.allCases.flatMap { items[$0] ?? [] }
            // Rows unloaded (provider off): keep the last ticks now, an empty list is never saved.
            for p in Platform.allCases where (items[p] ?? []).isEmpty { SelectionMemory.save(p, rows: oldValue[p] ?? []) }
            scheduleSelectionSave()
        }
    }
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
    /// `waiting(for:)` per set of platforms, until the rows or the hidden marks change: the window
    /// asks for it several times per redraw (tabs, filter, footer, subtitle, badge).
    @Published var loading: Set<Platform> = []
    @Published var loadError: [Platform: String] = [:]
    @Published var doctor: Doctor?
    /// Repos the person linked by hand, by `Store.key`; used where the platform names none.
    private(set) var repoLinks: [String: String] = RepoLink.load()
    /// Links a project to a repo. Returns a message when the text is no repo, nil when it worked; empty text removes the link.
    func linkRepo(_ i: Item, _ text: String) -> String? {
        let k = Self.key(i)
        if text.trimmingCharacters(in: .whitespaces).isEmpty { repoLinks[k] = nil }
        else if let r = RepoLink.normalize(text) { repoLinks[k] = r }
        else { return L("That is not a repo. Use owner/name or the repo's address.", "Das ist kein Repo. Nimm owner/name oder die Adresse des Repos.") }
        RepoLink.save(repoLinks)
        if let j = items[i.platform]?.firstIndex(where: { $0.id == i.id }) { items[i.platform]![j].repo = items[i.platform]![j].repo ?? repoLinks[k] }
        return nil
    }
    /// The deploy window as `deploys freeze` last said (FreezeNote polls it), for the rows' "why waiting" line.
    @Published var freezeReply: FreezeReply?
    private var rulesCache: (at: Date, rules: RulesConfig)?
    /// The rules file, read at most every 30 seconds (rows ask for it often).
    var rulesConfig: RulesConfig {
        if let c = rulesCache, Date().timeIntervalSince(c.at) < 30 { return c.rules }
        let r = RulesConfig.load(); rulesCache = (Date(), r); return r
    }
    /// Why a waiting row still waits, if something known says so (see WaitReason).
    func waitReason(_ i: Item) -> String? {
        guard i.hasNewCommits, i.state == .idle else { return nil }
        // The same rule as canLoad: Vercel needs its API too, not only the login.
        let keyOK: Bool? = doctor.map { i.platform == .vercel ? ($0.vercelLoggedIn && $0.vercelApi) : $0.renderKey }
        let f = freezeReply
        return WaitReason.text(.init(keyMissing: keyOK == false, observer: observer, freezeClosed: f?.closed == true, freezeReason: f?.reason,
                                     queue: queueText(i), holdRule: WaitReason.holdRule(project: i.id, name: i.name, platform: i.platform, in: rulesConfig),
                                     approvals: teamApprovals[i.name] ?? teamApprovals[i.id], opensAt: f?.closed == true ? f?.opensAt() : nil))
    }
    /// An observer by a shared list (deploy-center.json), as Settings > Team last read it.
    @Published var teamObserver = false
    /// Projects that need others' approval (deploy-center.json), by name: set where Settings → Team reads the config.
    @Published var teamApprovals: [String: Int] = [:]
    /// Observer mode: the window shows no deploy buttons, and the script would refuse anyway.
    var observer: Bool { doctor?.readonly == true || teamObserver }
    @Published var busyMessage: String?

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
    /// When a part last failed to load; the values from before stay and count as out of date.
    @Published var extrasFailedAt: [String: Date] = [:]
    private var loadingExtras = false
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
    func loadExtras() async {
        guard !loadingExtras else { return }
        loadingExtras = true; defer { loadingExtras = false }
        lastExtras = Date()
        Task { await checkProviders() }
        // Being added to (or taken off) a repo's observers list must not wait for Settings > Team.
        Task { await readTeamObserver() }
        // All three at once; each can take a minute (many API calls). A failure keeps the old values.
        let vercel = doctor?.vercelLoggedIn == true, github = doctor?.githubLoggedIn == true
        // Logged out of Vercel: the old costs would keep feeding the budget alarm.
        if !vercel, costs != nil { costs = nil; writeSnapshot() }
        async let c = vercel ? Self.extra(["costs", "14"], Costs.self) : nil
        async let t = Self.extra(["triggers"], [Trigger].self)
        async let b = github ? Self.extra(["github-budget"], Budget.self) : nil
        if let r = await c {
            if case .success(let v) = r {
                costs = withBaseline(v); checkBudget(); writeSnapshot()
                PhoneLinkModel.shared.update(savingPerMonth: savingPerMonth)
            }
            note("costs", r)
        }
        if let r = await t { if case .success(let v) = r { triggers = v }; note("triggers", r) }
        if let r = await b { if case .success(let v) = r { githubBudget = v; SavingsModel.shared.lastBudget = v; reloadWhenBudgetResets(v) }; note("github-budget", r) }
    }

    /// The GitHub budget is (nearly) spent: one reload shortly after it resets, so the counts come
    /// back without a click. Once per reset time, so a budget still low afterwards cannot loop.
    private var budgetReloadFor: Double?
    private func reloadWhenBudgetResets(_ b: Budget, now: Date = Date()) {
        guard let wait = Self.budgetReloadDelay(b, now: now), budgetReloadFor != b.reset else { return }
        budgetReloadFor = b.reset
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !self.screensAsleep else { return }
            // The counts are what is missing: read the budget again, then the lists.
            self.lastExtras = .distantPast
            await self.autoRefresh()
        }
    }
    /// Seconds until a reload after the reset (30 s later), or nil: budget not low, or the reset is
    /// past or more than an hour away (a wrong clock).
    nonisolated static func budgetReloadDelay(_ b: Budget, now: Date = Date()) -> Double? {
        guard b.remaining < 300 else { return nil }
        let wait = b.reset - now.timeIntervalSince1970 + 30
        return wait > 0 && wait <= 3630 ? wait : nil
    }
    /// Only the observer flag of `config --json`, so a field the rest of Settings > Team needs cannot stop it.
    private struct ReadonlyFlag: Decodable { struct Flag: Decodable { let value: Bool }; let readonly: Flag? }
    func readTeamObserver() async {
        if let t = try? await Tool.json(["config", "--json"], as: ReadonlyFlag.self, timeout: 60), let f = t.readonly { teamObserver = f.value }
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
        do { return .success(try await Tool.json(args, as: T.self, timeout: timeout)) } catch { return .failure(error) }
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
        guard days > 0, d.string(forKey: "lastStaleAlarm") != today else { return }
        let old = allItems.filter { i in
            i.hasNewCommits && i.state == .idle && i.deployable && !isHidden(i)
                && (i.oldestPendingAt.map { Date().timeIntervalSince($0) > Double(days) * 86400 } ?? false)
        }
        guard !old.isEmpty else { return }
        let oldest = old.sorted { ($0.oldestPendingAt ?? .distantFuture) < ($1.oldestPendingAt ?? .distantFuture) }
        d.set(today, forKey: "lastStaleAlarm")
        let n = old.count
        say(L("\(plural(n, "project waits", "projects wait")) for more than \(days) days",
              "\(plural(n, "Projekt wartet", "Projekte warten")) schon über \(days) Tage"),
            oldest.prefix(5).map(\.name).joined(separator: ", "), ok: false)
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
        let usual = durations.values.filter { !$0.isEmpty }.map { $0.reduce(0, +) / Double($0.count) / 60 }
        guard let eta = Self.queueETA(place: k + 1, parallel: maxParallel, usualMinutes: usual.isEmpty ? nil : usual.reduce(0, +) / Double(usual.count)) else { return place }
        return place + L(" (about \(eta) min)", " (etwa \(eta) Min)")
    }
    /// Minutes until a queued build starts: it waits for ceil(place / parallel) - 1 rounds of builds.
    /// Nil when it starts at once or the usual time is unknown.
    nonisolated static func queueETA(place: Int, parallel: Int, usualMinutes: Double?) -> Int? {
        guard let u = usualMinutes, u > 0, place > 1, parallel >= 1 else { return nil }
        let rounds = (place + parallel - 1) / parallel - 1
        return rounds > 0 ? max(1, Int((Double(rounds) * u).rounded())) : nil
    }

    /// The month at the pace of the last 7 whole days of builds, nil without costs.
    var monthPace: Double? { costs.flatMap { Self.monthPace($0.days, today: CostsSheet.today()) } }
    /// The line under the deploy confirmation: what the chosen builds cost, about (an average build
    /// of the week each, where known), and a warning once the month's pace is past the budget.
    nonisolated static func costNote(perBuild: [Double?], month: Double?, budget: Double) -> String {
        var parts: [String] = []
        let known = perBuild.compactMap { $0 }
        if !known.isEmpty {
            let sum = known.reduce(0, +).formatted(.currency(code: "USD"))
            parts.append(known.count == perBuild.count
                         ? L("These builds cost about \(sum).", "Diese Builds kosten etwa \(sum).")
                         : L("About \(sum) for \(known.count) of \(perBuild.count) builds (the others unknown).",
                             "Etwa \(sum) für \(known.count) von \(perBuild.count) Builds (die anderen unbekannt)."))
        }
        if budget > 0, let m = month, m > budget {
            parts.append(L("The monthly budget of \(budget.formatted(.currency(code: "USD"))) is used up at this pace (≈ \(m.formatted(.currency(code: "USD")))).",
                           "Das Monatsbudget von \(budget.formatted(.currency(code: "USD"))) ist bei diesem Tempo aufgebraucht (≈ \(m.formatted(.currency(code: "USD"))))."))
        }
        return parts.isEmpty ? "" : "\n\n" + parts.joined(separator: " ")
    }
    /// The short form for the bottom bar: "≈ $0.42" for the known builds, "≈ $0.42+" when some are unknown, "" when none is.
    nonisolated static func selectionCost(perBuild: [Double?]) -> String {
        let known = perBuild.compactMap { $0 }
        guard !known.isEmpty else { return "" }
        let sum = known.reduce(0, +).formatted(.currency(code: "USD"))
        return "≈ " + sum + (known.count < perBuild.count ? "+" : "")
    }
    /// Build costs for the month (see `CostForecast.monthEstimate`): so far plus the pace of the last
    /// 7 whole days for the days to come (billing days are UTC, like `today`).
    nonisolated static func monthPace(_ days: [Costs.Day], today: String) -> Double? {
        CostForecast.monthEstimate(days, today: today)
    }

    /// Once a day: if the pace of the last 7 days passes 80 % of the monthly budget (Settings), say so.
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
    /// A live deploy of a critical project asks for its name; previews and observers do not.
    /// Migrations in what waits ask for a tick first (FEA-036), in the same places.
    private func namesTyped(_ items: [Item], preview: Bool, sha: String? = nil) -> Bool {
        guard !preview, !observer else { return true }
        let migrating = MigrationCheck.on ? items.filter { MigrationCheck.needed($0, sha: sha) } : []
        if !migrating.isEmpty, !MigrationCheck.confirm(migrating) { return false }
        return items.filter(isCritical).allSatisfy { NameCheck.confirm(Demo.mask($0.name)) }
    }
    /// One project's builds at the week's pace, a month long. Nil when its costs are not known.
    nonisolated static func projectMonth(build: Double, days: Int) -> Double? { days > 0 ? build / Double(days) * 30 : nil }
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
                L("At this pace ≈ \(m.formatted(.currency(code: "USD"))) a month, budget \(b.formatted(.currency(code: "USD")))",
                  "Bei diesem Tempo ≈ \(m.formatted(.currency(code: "USD"))) im Monat, Budget \(b.formatted(.currency(code: "USD")))"), ok: false)
        }
    }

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
        let m = month.formatted(.currency(code: "USD")), b = budget.formatted(.currency(code: "USD"))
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
    func checkProviders() async {
        let feeds = enabledProviders.compactMap { p in p.statusFeed.map { (p.label, $0.absoluteString) } }
            + ProviderInfo.watchedGitHosts(repos: allItems.map(\.repo)).map { ($0.label, $0.feed) }
        // (index, the issue text, or nil when fine; `failed`: the page itself could not be read)
        let found = await withTaskGroup(of: (Int, String?, Bool).self) { group -> [(Int, String?, Bool)] in
            for (k, feed) in feeds.enumerated() {
                group.addTask {
                    guard let url = URL(string: feed.1),
                          let (data, _) = try? await Self.statusSession.data(for: URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 10)),
                          let st = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["status"] as? [String: Any],
                          let indicator = st["indicator"] as? String else { return (k, nil, true) }
                    // Planned maintenance is no outage.
                    guard indicator != "none", indicator != "maintenance" else { return (k, nil, false) }
                    return (k, "\(feed.0): \(st["description"] as? String ?? indicator)", false)
                }
            }
            var out: [(Int, String?, Bool)] = []
            for await r in group { out.append(r) }
            return out
        }
        // A status page that could not be read says nothing: what it said before stays.
        let kept = found.filter { $0.2 }.compactMap { r in providerIssues.first { $0.hasPrefix(feeds[r.0].0 + ":") }.map { (r.0, $0) } }
        let issues = (found.compactMap { r in r.1.map { (r.0, $0) } } + kept).sorted { $0.0 < $1.0 }.map(\.1)
        if providerIssues != issues { providerIssues = issues }
    }

    // MARK: Autofix and auto-deploy allowances, read with the lists (both are local and cheap)

    @Published var autofix: AutofixReport? { didSet { fireIndex = Dictionary(grouping: autofix?.fires ?? [], by: \.project) } }
    /// Fires by project name, so a redraw does not scan every fire for every row.
    private(set) var fireIndex: [String: [AutofixReport.Fire]] = [:]
    @Published var allowances: [AutoDeployAllowance] = []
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
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    guard let self else { return }
                    if case .success(let r)? = await Self.extra(["scan", "status", "--json"], ScanReport.self) { self.scan = r }
                    if self.scan?.anyRunning != true { self.scanPoll = nil; return }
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

    /// "Security check": OSV-Scanner, gitleaks and Semgrep on the repo, read-only, in the background.
    func securityCheck(_ i: Item) async {
        guard let repo = i.repo, canCheck(i) else { return }
        let key = Self.key(i), name = Demo.mask(i.name)
        scanStarting.insert("check:" + repo); defer { scanStarting.remove("check:" + repo) }
        do {
            _ = try await Tool.run(["check", "start", repo, i.ref ?? "main"], timeout: 60)
            tell(L("\(name): security check started", "\(name): Sicherheits-Check gestartet"),
                 L("OSV-Scanner, gitleaks and Semgrep, read-only", "OSV-Scanner, gitleaks und Semgrep, nur lesend"), ok: true, key: key)
        } catch {
            tell(L("\(name): security check not started", "\(name): Sicherheits-Check nicht gestartet"), error.localizedDescription, ok: false, key: key)
        }
        await loadScanStatus()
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
                 ok: false, key: key)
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
        // A failure keeps the last allowances: their badge warns about costs.
        if case .success(let r)? = await g, r.allowances != allowances { allowances = r.allowances }
    }

    /// Hand-overs the person waved away ("No fix PR" read and done with), kept on this Mac.
    @Published private(set) var dismissedFires: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "autofixDismissed") ?? [])
    /// Oldest first, so the cap of 100 drops the oldest, not random ones.
    private var dismissedOrder: [String] = UserDefaults.standard.stringArray(forKey: "autofixDismissed") ?? []
    nonisolated static func fireKey(_ i: Item, _ f: AutofixReport.Fire) -> String { "\(i.platform.cli)/\(i.name)@\(Int(f.at))" }
    /// Hides the row's autofix chip until a newer hand-over; the button is free again.
    func dismissAutofix(_ i: Item) {
        guard let f = (fireIndex[i.name] ?? []).filter({ ($0.platform?.lowercased() ?? i.platform.cli) == i.platform.cli }).max(by: { $0.at < $1.at }) else { return }
        let key = Self.fireKey(i, f)
        dismissedOrder.removeAll { $0 == key }; dismissedOrder.append(key)
        if dismissedOrder.count > 100 { dismissedOrder.removeFirst(dismissedOrder.count - 100) }
        dismissedFires = Set(dismissedOrder)
        UserDefaults.standard.set(dismissedOrder, forKey: "autofixDismissed")
    }
    func allowance(_ i: Item, now: Date = Date()) -> AutoDeployAllowance? {
        allowances.first { $0.covers(i) && $0.expiresAt > now }
    }
    var activeAllowances: [AutoDeployAllowance] { allowances.filter { $0.expiresAt > Date() } }
    /// Failed builds a Claude session is working on, over both platforms (the menu bar).
    var fixingCount: Int {
        guard autofix != nil else { return 0 }
        return allItems.filter { if case .fixing? = autofixState($0) { return true } else { return false } }.count
    }
    /// The button: the last deploy failed and no session or fix PR is on it already.
    func canFixWithClaude(_ i: Item) -> Bool {
        guard i.lastFailed, i.repo != nil, !i.state.isActive else { return false }
        // .noPR too: the script does not hand the same failed build over twice.
        switch autofixState(i) {
        // A session or a PR is on it, or autofix cannot work on this repo.
        case .fixing?, .prOpen?, .merged?, .noPR?, .unsupported?: return false
        // Waiting for a rate limit or not started, or handed back: no session works on it, so a try by hand is fine.
        default: return true
        }
    }

    /// A merged fix ticks its row once, so deploying it is one click; unticking is respected.
    func preselectMergedFixes() {
        guard !observer else { return }   // nothing to deploy from this Mac
        let d = UserDefaults.standard
        let before = d.stringArray(forKey: "autofixPreselected") ?? []
        var seen = before
        var current = Set<String>()
        for p in Platform.allCases {
            var rows = items[p] ?? []   // changed locally, written back once
            var touched = false
            for k in rows.indices {
                let i = rows[k]
                guard case .merged(let sha, _, _)? = autofixState(i), i.deployable, !i.state.isActive, !isHidden(i) else { continue }
                let key = RowAutofix.preselectKey(i, sha: sha)
                current.insert(key)
                if seen.contains(key) { continue }
                seen.append(key); rows[k].selected = true; touched = true
            }
            if touched { items[p] = rows }
        }
        let kept = Self.keepPreselected(seen, current: current)
        if kept != before { d.set(kept, forKey: "autofixPreselected") }
    }
    /// The last 100 keys, and always those of rows still showing a merged fix, so one is not ticked again.
    nonisolated static func keepPreselected(_ seen: [String], current: Set<String>) -> [String] {
        let recent = Set(seen.suffix(100))
        return seen.filter { recent.contains($0) || current.contains($0) }
    }

    /// "Fix with Claude": `deploys autofix --only <platform> <project>`, the answer as a toast.
    func fixWithClaude(_ i: Item) async {
        let key = Self.key(i)
        guard !autofixBusy(i) else { return }
        if let r = autofix, !r.ready { offerAutofixSetup(); return }
        let name = Demo.mask(i.name)
        guard Self.safeArg(i.name) else { tell(L("\(name): not handed to Claude", "\(name): nicht an Claude übergeben"), L("The name starts with \"-\".", "Der Name beginnt mit \"-\"."), ok: false, key: key); return }
        autofixRunning.insert(key); defer { autofixRunning.remove(key) }
        do {
            let out = String(data: try await Tool.run(["autofix", "--only", i.platform.cli, i.name], timeout: 300), encoding: .utf8) ?? ""
            let last = out.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            tell(L("\(name): handed to Claude", "\(name): an Claude übergeben"), last, ok: true, key: key)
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
    }

    /// A name from an API that the script would read as an option ("-x", "--all") is never passed on.
    nonisolated static func safeArg(_ s: String) -> Bool { !s.isEmpty && !s.hasPrefix("-") }
    /// `autofix --only` exits 5 without a routine or its token; the text is only the fallback of an older script.
    nonisolated static func autofixNotSetUp(_ error: Error) -> Bool {
        if let e = error as? ToolError, e.exitCode == 5 { return true }
        return error.localizedDescription.localizedCaseInsensitiveContains("no routine")
    }

    /// A toast and a line in the messages, names scrubbed in demo mode.
    private func tell(_ title: String, _ body: String, ok: Bool, key: String) {
        let b = Demo.scrub(body, items: allItems)
        let text = LogTools.maskSecrets(title + (b.isEmpty ? "" : " – " + b))
        // Once, masked: show() would log a second copy (without the project) when not told it is logged.
        show(Toast(text: text, ok: ok), logged: true)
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
            guard let data = try? Data(contentsOf: cacheURL(p)), let list = try? Self.decode(p, data) else { continue }
            items[p] = list
            fromCache.insert(p)
            loadedAt[p] = (try? FileManager.default.attributesOfItem(atPath: cacheURL(p).path)[.modificationDate]) as? Date
        }
    }

    /// Rows of the last answer that could not be read, by platform (0 = all read).
    @Published var droppedRows: [Platform: Int] = [:]
    private func writeCache(_ p: Platform, _ data: Data) {
        // Project, repo and commit texts: readable by this user only, like the messages. Off the main thread.
        let url = cacheURL(p)
        Task.detached(priority: .utility) { try? PrivateFile.write(data, to: url) }
    }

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
        Task { if let c = try? await Tool.json(["config", "--json"], as: TeamConfig.self, timeout: 60) {
            teamObserver = c.readonly.value; teamApprovals = Dictionary(c.guarded.map { ($0.name, $0.approvals) }, uniquingKeysWith: { a, _ in a }) } }
        Task.detached(priority: .utility) { PrivateFile.sweepTemp(in: [Self.cacheDir, QuitApps.configDir, QuitApps.configDir.appendingPathComponent("perf")]) }
        if !UserDefaults.standard.bool(forKey: "migratedCacheV2") {
            for p in Platform.allCases { try? FileManager.default.removeItem(at: Self.cacheDir.appendingPathComponent("\(p.cli)-v1.json")) }
            UserDefaults.standard.set(true, forKey: "migratedCacheV2")
        }
        Journal.migrate()
        // The Cancel of the rollback countdown (see countDownToRollback).
        NotifyRouter.shared.install()
        NotifyRouter.shared.onCancel = { [weak self] id in self?.cancelRollback(String(id.dropFirst(Store.rollbackPrefix.count))) }
        // A click on "X is live" / "X failed" brings the window up on that project.
        NotifyRouter.shared.onOpen = { [weak self] project in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            if let project { self.pendingShow = ShowRequest(name: project, key: nil) }
            // An open window comes to the front; only without one is a new one asked for.
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) {
                w.makeKeyAndOrderFront(nil)
            } else { self.windowRequest += 1 }
        }
        // "Show log" / "Roll back …" in a failure's notification: the window, then the log or the question.
        NotifyRouter.shared.onAction = { [weak self] action, key in
            guard let self else { return }
            // "Turn off" works in the background; it needs no window.
            if action == NotifyRouter.autoOffAction { self.turnOffAutoDeploy(key: key); return }
            NotifyRouter.shared.onOpen?(nil)
            if action == NotifyRouter.logAction { self.pendingLog = key } else if !self.observer { self.pendingRollback = key }
        }
        // Back in the app: the failures were seen, their second reminders go.
        // The window comes to the front: lists older than a couple of minutes are read at once, not at the next round.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Notify.dropEscalations(); Notify.clearDeliveredSuccesses() }
            Task { @MainActor in
                guard let self, Self.frontRefreshDue(since: self.lastAutoRefresh) else { return }
                await self.autoRefresh()
            }
        }
        // After sleep the lists can be hours old, and the daily reminder may be overdue.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)   // the network needs a moment
                await self?.autoRefresh(); self?.remindIfDue(); self?.summaryIfDue(); Notify.catchUpDigest()
            }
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
                if Date().timeIntervalSince(self.lastAutoRefresh) > Double(self.effectiveRefreshMinutes) * 60 { await self.autoRefresh(); self.remindIfDue(); self.summaryIfDue() }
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
            // Short naps, so a new interval in Settings counts at once and not after the old one ran out.
            var last = Date()
            while !Task.isCancelled {
                // A loose timer lets macOS bundle wake-ups.
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(15))
                // Screens asleep: nobody looks; one round when they wake (below). Low Power Mode or a
                // low GitHub budget: less often (effectiveRefreshMinutes).
                // A refresh in between (the window came to the front, the Mac woke) counts as a round too.
                guard !screensAsleep, online, Self.refreshDue(since: max(last, lastAutoRefresh), minutes: effectiveRefreshMinutes) else { continue }
                last = Date()
                await autoRefresh()
                await PhoneLinkModel.shared.pushIfStale()
                remindIfDue(); summaryIfDue()
            }
        }
    }
    private var lastAutoRefresh = Date()

    // effectiveRefreshMinutes, refreshMinutes(base:…) and frontRefreshDue: PollPace.swift.
    nonisolated static func refreshDue(since last: Date, minutes: Int, now: Date = Date()) -> Bool {
        now.timeIntervalSince(last) >= Double(minutes) * 60
    }

    private var knownParallel = 0
    private var screensAsleep = false

    /// Minutes between automatic reloads (Settings).
    var refreshMinutes: Int {
        let m = UserDefaults.standard.integer(forKey: "refreshMinutes")
        return m >= 5 ? m : 15
    }

    func start() async {
        if items.values.allSatisfy({ $0.isEmpty }) { readCache() }
        do {
            doctor = try await Tool.json(["doctor"], as: Doctor.self); doctorError = nil
        } catch {
            doctorError = error.localizedDescription; return
        }
        guard doctor?.jq == true else { return }
        // Before anything that asks `observer`: a team observer Mac must not act as a normal one in the meantime.
        Task { await readTeamObserver() }
        if scriptVersion == nil {
            Task { if let v = try? await Tool.run(["--version"], timeout: 10) {
                scriptVersion = String(decoding: v, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
        }
        await loadProviders()
        // Both at once: each takes several seconds. A platform switched off in Settings is not read.
        let v = canLoad(.vercel), r = canLoad(.render)
        async let a: Void = v ? load(.vercel) : ()
        async let b: Void = r ? load(.render) : ()
        _ = await (a, b)
        resumeFollowed()
        await loadAgentStatus()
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
    private var resumed = false
    /// Once per run, after the first lists: what was followed before the restart, at most 2 hours old.
    private func resumeFollowed() {
        guard !resumed else { return }
        resumed = true
        var all = Self.readFollowed()
        for (key, f) in all {
            guard Date().timeIntervalSince1970 - f.startedAt < 7200, let p = Platform.allCases.first(where: { $0.cli == f.platform }),
                  let k = items[p]?.firstIndex(where: { $0.id == f.id }), items[p]![k].state == .idle else { all[key] = nil; continue }
            items[p]![k].deployId = f.deployId
            items[p]![k].startedAt = Date(timeIntervalSince1970: f.startedAt)
            items[p]![k].state = .running(L("followed again after a restart", "nach dem Neustart weiter verfolgt"))
            let item = items[p]![k]
            Task { try? await follow(item, deployId: f.deployId, url: item.link, preview: f.preview, rolledBack: f.rolledBack, sha: f.sha, resumed: true) }
        }
        writeFollowed(all)
        holdAwake()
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
    private var loadGeneration: [Platform: Int] = [:]
    /// Reads under way, by platform: a second call waits for the running one instead of starting
    /// another heavy `deploys … json`. `fresh` waits for it and then reads again (after a change).
    private var inflight: [Platform: (gen: Int, task: Task<Void, Never>)] = [:]
    func load(_ p: Platform, fresh: Bool = false) async {
        if let running = inflight[p] {
            await running.task.value
            if !fresh { return }
        }
        let gen = (loadGeneration[p] ?? 0) + 1
        let task = Task { await self.read(p, gen: gen) }
        inflight[p] = (gen, task)
        await task.value
        if inflight[p]?.gen == gen { inflight[p] = nil }
    }
    private func read(_ p: Platform, gen: Int) async {
        loadGeneration[p] = gen
        loading.insert(p); loadError[p] = nil
        defer { if loadGeneration[p] == gen { loading.remove(p) } }
        do {
            // Big accounts (many projects, each with GitHub calls) take minutes; 120 s was too short.
            let data = try await Tool.run([p.cli, "json"], timeout: 240)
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
            emptyOnce.remove(p); retryAttempts[p] = nil
            merge(p, fresh)
            pruneDurations(p, keeping: fresh)
            writeCache(p, data)
            let dropped = DecodeStats.take("\(p.cli) json")
            if dropped > 0, dropped != droppedRows[p] {
                show(Toast(text: L("\(p.rawValue): \(dropped) rows could not be read and are hidden – details in the log.", "\(p.rawValue): \(dropped) Zeilen waren nicht lesbar und fehlen – Details im Log."), ok: false))
            }
            droppedRows[p] = dropped
            fromCache.remove(p); loadedAt[p] = Date(); lastLoadError[p] = nil
            recordHistory()
            writeSnapshot()
            resumeWatches()
            Spotlight.update(allItems.filter { !isHidden($0) })
            checkStale()
        } catch {
            guard loadGeneration[p] == gen else { return }
            loadError[p] = error.localizedDescription
            lastLoadError[p] = LoadFailure(message: error.localizedDescription, at: Date())
            if Self.isAuthFailure(error.localizedDescription) { Task { await recheckDoctor() } }
            else { scheduleRetry(p) }
        }
    }

    /// A list that failed for another reason than the login (a hiccup, a slow answer) is asked for again: after about
    /// 25 s, then twice as long each time, at most 5 times. A success or a manual refresh starts the count anew.
    private var retryAttempts: [Platform: Int] = [:]
    private var retryTasks: [Platform: Task<Void, Never>] = [:]
    nonisolated static func retryDelay(attempt: Int) -> Int { attempt >= 5 ? 0 : min(25 << attempt, 400) }
    private func scheduleRetry(_ p: Platform) {
        let n = retryAttempts[p] ?? 0
        let delay = Self.retryDelay(attempt: n)
        guard delay > 0, retryTasks[p] == nil else { return }
        retryAttempts[p] = n + 1
        retryTasks[p] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.retryTasks[p] = nil
            guard self.loadError[p] != nil, self.online, self.canLoad(p), self.deploysBusy == false else { return }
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
                if up && !was { self.retryAttempts = [:]; await self.autoRefresh() }
            }
        }
        m.start(queue: DispatchQueue(label: "deploycenter.path", qos: .utility))
    }

    /// A login or key that was fine at the start and has run out since: the script says
    /// "HTTP 401/403", "wrong or expired" or "not logged in".
    nonisolated static func isAuthFailure(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["http 401", "http 403", "wrong or expired", "not logged in", "vercel login", "bad credentials"].contains { t.contains($0) }
    }
    /// After a load failed for its login: the doctor again, so the setup view appears. One at a
    /// time and at most every 5 minutes, since both platforms can fail at once.
    private var lastAuthDoctor = Date.distantPast
    private func recheckDoctor() async {
        guard Date().timeIntervalSince(lastAuthDoctor) > 300 else { return }
        lastAuthDoctor = Date()
        if let fresh = try? await Tool.json(["doctor"], as: Doctor.self, timeout: 60) { doctor = fresh; doctorError = nil; lastDoctor = Date() }
    }

    /// A reload keeps what the person did: ticks stay, a deploy being followed keeps its state.
    /// How a deploy ended stays only while the branch is where it was; a new commit makes the row wait again.
    func merge(_ p: Platform, _ fresh: [Item]) {
        let again = Self.autoOnAgain(old: items[p] ?? [], fresh: fresh).filter { allowance($0) == nil }
        defer { for i in again { autoBackOn(i) } }
        let had = items[p] ?? []
        let old = Dictionary(had.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The first read of a run brings back the ticks of the last one.
        let fresh = had.isEmpty ? SelectionMemory.restore(fresh, remembered: SelectionMemory.load(p)) : fresh
        items[p] = fresh.map { n in
            var n = n
            if n.repo == nil, let linked = repoLinks[Self.key(n)] { n.repo = linked }
            if let o = old[n.id] {
                n.selected = o.selected && n.deployable
                if Self.keepsState(old: o, fresh: n) {
                    // A deploy being followed keeps what cancelling, the timer and promoting need.
                    n.state = o.state; n.deployId = o.deployId; n.startedAt = o.startedAt; n.previewId = o.previewId
                }
            }
            return n
        }
    }

    /// Rows whose auto-deploy was off at the last read and is on now (FEA-060): someone turned it on
    /// in the dashboard, or a new connection did. The first read of a run says nothing.
    nonisolated static func autoOnAgain(old: [Item], fresh: [Item]) -> [Item] {
        let was = Dictionary(old.map { ($0.id, $0.auto) }, uniquingKeysWith: { a, _ in a })
        return fresh.filter { $0.auto && was[$0.id] == false }
    }
    /// A word and, outside observer mode, "Turn off" in the toast and the notification; one click,
    /// nothing turns off by itself.
    private func autoBackOn(_ item: Item) {
        let name = Demo.mask(item.name), key = Self.key(item)
        let title = L("Auto-deploy is on again for \(name)", "Auto-Deploy ist wieder an bei \(name)")
        let body = L("Every push builds again (costs build minutes).", "Jeder Push baut wieder (kostet Build-Minuten).")
        log(Message(date: Date(), text: title, ok: false))
        guard !observer else { Notify.post(title, body, project: item.name); show(Toast(text: title, ok: false)); return }
        Notify.post(title, body, project: item.name, key: key, autoOn: true)
        show(Toast(text: title, ok: false, undoLabel: L("Turn off", "Ausschalten"), undo: { [weak self] in self?.turnOffAutoDeploy(key: key) }))
    }
    /// "Turn off" from the toast or the notification, by `Store.key`.
    func turnOffAutoDeploy(key: String) {
        guard !observer, let i = item(key: key), i.auto else { return }
        Task { await turnOffAutoDeploy(i) }
    }

    /// Whether a reload keeps the row's state: always while it runs; an end state (live, failed,
    /// skipped) only while the branch has no commit that came after it.
    nonisolated static func keepsState(old o: Item, fresh n: Item) -> Bool {
        if o.state == .idle { return false }
        if o.state.isActive { return true }
        guard let was = o.headSha, !was.isEmpty, let now = n.headSha else { return false }
        return was == now
    }

    nonisolated private static func decode(_ p: Platform, _ data: Data) throws -> [Item] {
        switch p {
        case .vercel:
            return try decodeLossy(VercelProject.self, from: data, label: "vercel json", maxBadShare: 0.3).map { v in
                v.item(id: v.name, platform: .vercel,
                       detail: v.repo.map { "\($0) · \(v.ref ?? "main")" } ?? L("no Git repository", "kein Git-Repo"),
                       note: v.auto ? L("deploys on every push", "deployt bei jedem Push")
                           : (v.deployable ? nil : L("repo unknown", "Repo unbekannt")),
                       link: v.domain.map { "https://\($0)" }, latestState: v.latestState)
            }
        case .render:
            return try decodeLossy(RenderService.self, from: data, label: "render json", maxBadShare: 0.3).map { r in
                // Render's lastState is its newest attempt already.
                var i = r.item(id: r.id, platform: .render,
                               detail: Self.typeName(r.type) + (r.repo.map { " · \($0) · \(r.ref ?? "main")" } ?? ""),
                               note: r.paused ? L("suspended", "pausiert") : (r.auto ? L("deploys on every push", "deployt bei jedem Push") : nil),
                               link: r.url, latestState: r.lastState)
                i.kind = r.type
                return i
            }
        }
    }

    /// Lists only, both platforms; costs and triggers cost many GitHub calls and stay manual.
    /// Not while something is deploying, so nothing being followed is disturbed.
    private var lastDoctor = Date()
    /// The wake handler and the loop can both call `autoRefresh`; `loading` is set only after the
    /// doctor's await, so this flag keeps a second round from starting meanwhile.
    private var refreshInFlight = false
    func autoRefresh() async {
        guard loading.isEmpty, !refreshInFlight else { return }
        refreshInFlight = true; defer { refreshInFlight = false }
        lastAutoRefresh = Date()
        if doctor == nil { await start(); return }
        // Something was missing (a login, the Render key): ask again, at most every 30 minutes.
        if let d = doctor, !(d.vercelLoggedIn && d.vercelApi && d.renderKey && d.githubLoggedIn != false),
           Date().timeIntervalSince(lastDoctor) > Timing.doctorEvery {
            lastDoctor = Date()
            if let fresh = try? await Tool.json(["doctor"], as: Doctor.self, timeout: 60) { doctor = fresh; doctorError = nil }
        }
        // Both platforms load, a deploy under way too: `merge` keeps the state of an active row
        // (deploy id, timer, preview id), so the list stays current and the row is not touched.
        let v = canLoad(.vercel), r = canLoad(.render)
        async let a: Void = v ? load(.vercel) : ()
        async let b: Void = r ? load(.render) : ()
        _ = await (a, b)
        await loadAgentStatus()
        // Costs and strays cost many calls: hourly. The status feeds are cheap: every time.
        // In Low Power Mode costs and strays wait (many calls); the status feeds stay.
        if Date().timeIntervalSince(lastExtras) > Timing.extrasEvery, !ProcessInfo.processInfo.isLowPowerModeEnabled { await loadExtras() } else { await checkProviders() }
    }

    // MARK: What is waiting on GitHub, over both platforms

    struct Waiting { var projects = 0, commits = 0, prs = 0, openPRs = 0 }
    /// A row that waits on the person: changes on GitHub, nothing under way, deployable, not hidden.
    /// The tab count, "Changed only", "select changed" and the summary all use this one rule.
    func isWaiting(_ i: Item) -> Bool { i.hasNewCommits && i.state == .idle && i.deployable && !isHidden(i) }
    var waiting: Waiting { waiting(for: Platform.allCases) }
    /// The summary as one sentence, for "Read the summary" (FEA-127).
    var spokenSummary: String {
        let all = Platform.allCases.flatMap { (items[$0] ?? []).filter { !isHidden($0) } }
        return Speech.summary(waiting: waiting.projects, failed: all.filter { $0.lastFailed }.count, running: all.filter { $0.state.isActive }.count)
    }
    /// What waits on these platforms only (a tab), or on all of them.
    func waiting(for platforms: [Platform]) -> Waiting {
        let cacheKey = platforms.map(\.cli).joined(separator: ",")
        if let w = waitingCache[cacheKey] { return w }
        let w = countWaiting(platforms)
        waitingCache[cacheKey] = w
        return w
    }
    private var waitingCache: [String: Waiting] = [:]
    private func countWaiting(_ platforms: [Platform]) -> Waiting {
        var w = Waiting()
        let all = platforms.flatMap { items[$0] ?? [] }
        // Projects of one repo (frontend + backend) share their commits and PRs: count them once.
        // Keyed by repo and branch: staging on `develop` and production on `main` wait for different commits.
        var perRepo: [String: (commits: Int, prs: Int)] = [:]
        // What the person hid, or what the app cannot deploy, is not waiting on them.
        for i in all where isWaiting(i) {
            w.projects += 1
            if let r = i.repo {
                let key = r + "#" + (i.ref ?? "main")   // no branch named: the default, as the row shows
                let o = perRepo[key] ?? (0, 0)
                perRepo[key] = (max(o.commits, i.pendingCommits ?? 0), max(o.prs, i.pendingPRs ?? 0))
            } else {
                w.commits += i.pendingCommits ?? 0; w.prs += i.pendingPRs ?? 0
            }
        }
        for v in perRepo.values { w.commits += v.commits; w.prs += v.prs }
        // Open pull requests belong to a repo, and several projects can share one.
        var seen = Set<String>()
        for i in all where !isHidden(i) { if let r = i.repo, let n = i.openPRs, seen.insert(r).inserted { w.openPRs += n } }
        return w
    }

    nonisolated static func typeName(_ t: String) -> String {
        switch t {
        case "web_service": return L("Web Service", "Webdienst")
        case "static_site": return L("Static Site", "Statische Seite")
        case "cron_job": return L("Cron Job", "Cronjob")
        case "background_worker": return L("Worker", "Hintergrunddienst")
        case "private_service": return L("Private Service", "Privater Dienst")
        // A type Render added later: readable words instead of the raw code.
        default: return t.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    func selected(_ p: Platform) -> [Item] { (items[p] ?? []).filter { $0.selected } }
    func autoOn(_ p: Platform) -> [Item] { (items[p] ?? []).filter { $0.auto } }
    func changedCount(_ p: Platform) -> Int { waiting(for: [p]).projects }

    func toggle(_ p: Platform, _ id: String) {
        guard let i = items[p]?.firstIndex(where: { $0.id == id }), items[p]![i].deployable else { return }
        items[p]![i].selected.toggle()
    }

    func clearSelection(_ p: Platform) {
        guard var rows = items[p], rows.contains(where: \.selected) else { return }
        for i in rows.indices { rows[i].selected = false }
        items[p] = rows
    }

    /// Ticks what waits (never a hidden project). `only` (row keys, `Store.key`) limits it to what
    /// the window shows, so a search or filter does not tick rows the person cannot see.
    func selectChanged(_ p: Platform, only keys: Set<String>? = nil) {
        guard var rows = items[p] else { return }
        var touched = false
        for i in rows.indices where isWaiting(rows[i]) && (keys?.contains(Self.key(rows[i])) ?? true) {
            rows[i].selected = true; touched = true
        }
        if touched { items[p] = rows }
    }

    func turnOffAutoDeploy(_ p: Platform) async {
        busyMessage = L("Turning off auto-deploy …", "Schalte Auto-Deploy aus …")
        defer { busyMessage = nil }
        let before = autoOn(p).count
        var failure: String?
        do { _ = try await Tool.run([p.cli, "autodeploy-off", "--all"]) }
        catch { failure = error.localizedDescription }
        await load(p, fresh: true)
        // After the reload, which clears loadError: the toast and the messages keep it.
        let left = autoOn(p).count
        if let failure {
            say(L("\(p.rawValue): auto-deploy not turned off everywhere", "\(p.rawValue): Auto-Deploy nicht überall ausgeschaltet"),
                L("Still on for \(left) of \(before). ", "Noch an bei \(left) von \(before). ") + failure, ok: false)
        } else {
            say(L("\(p.rawValue): auto-deploy turned off for \(before - left) projects", "\(p.rawValue): Auto-Deploy bei \(before - left) Projekten ausgeschaltet"), "", ok: true)
        }
    }

    /// Auto-deploy off for one project only (the first start's step 3).
    func turnOffAutoDeploy(_ item: Item) async {
        busyMessage = L("Turning off auto-deploy …", "Schalte Auto-Deploy aus …")
        defer { busyMessage = nil }
        do {
            _ = try await Tool.run([item.platform.cli, "autodeploy-off", item.id])
            await load(item.platform, fresh: true)
            say(L("Auto-deploy is off for \(Demo.mask(item.name))", "Auto-Deploy ist aus bei \(Demo.mask(item.name))"), "", ok: true)
        } catch {
            await load(item.platform, fresh: true)
            say(L("Auto-deploy not turned off", "Auto-Deploy nicht ausgeschaltet"), error.localizedDescription, ok: false)
        }
    }

    func saveRenderKey(_ key: String) async -> String? {
        // The same cleaning as for an account: no quotes, spaces or backslashes; the key never in the error text.
        guard let clean = Accounts.cleanKey(key) else {
            return L("This does not look like a key (no spaces or quotes allowed).", "Das sieht nicht wie ein Schlüssel aus (keine Leerzeichen oder Anführungszeichen).")
        }
        do {
            _ = try await Tool.run(["render", "set-key"], stdin: clean)
            // A failed check keeps the last answer: nil would mean "not set up" and a fresh start.
            if let fresh = try? await Tool.json(["doctor"], as: Doctor.self) { doctor = fresh }
            await load(.render, fresh: true)
            TokenAge.save(TokenAge.reset(TokenAge.load(), id: "render"))
            return nil
        } catch { return LogTools.maskSecrets(error.localizedDescription.replacingOccurrences(of: clean, with: "…")) }
    }

    /// Rows whose last deploy was cancelled by the person: not a failure in the journal or the summary.
    private var endedByCancel: Set<String> = []
    /// A deploy ended in an error; one the person cancelled is not an error (menu bar badge).
    var hasFailedDeploy: Bool {
        items.contains { p, list in
            list.contains { i in
                if case .failed = i.state { return !endedByCancel.contains("\(p.cli)/\(i.id)") }
                return false
            }
        }
    }
    /// Names of rows a deploy was started for, so the result survives the row leaving the list.
    private var rowNames: [String: String] = [:]
    /// Started inside a closed deploy window, with the reason given: journaled as "forced".
    private var forcedReasons: [String: String] = [:]
    private func set(_ p: Platform, _ id: String, _ s: RunState, countsAsLive: Bool = true, cancelled byPerson: Bool = false, deployedSha: String? = nil) {
        guard let i = items[p]?.firstIndex(where: { $0.id == id }) else {
            // The row is gone (project deleted, platform switched off, list reloaded): the result of a
            // deploy that just ended still goes into the journal and the messages.
            if let name = rowNames["\(p.cli)/\(id)"] {
                switch s {
                case .done: Journal.append(JournalEntry(platform: p.rawValue, name: name, result: countsAsLive ? "live" : "rollback", seconds: nil, detail: nil))
                           say(L("\(name) is live", "\(name) ist live"), p.rawValue, ok: true)
                case .failed(let m):
                    Journal.append(JournalEntry(platform: p.rawValue, name: name, result: byPerson ? "cancelled" : "failed", seconds: nil, detail: m))
                    say(byPerson ? L("\(name) cancelled", "\(name) abgebrochen") : L("\(name) failed", "\(name) fehlgeschlagen"), m, ok: byPerson)
                default: break
                }
            }
            return
        }
        defer { holdAwake() }
        rowNames["\(p.cli)/\(id)"] = items[p]![i].name
        let was = items[p]![i].state
        items[p]![i].state = s
        if was.isActive != s.isActive { scheduleSnapshot() }
        holdAwake()
        let runKey = "\(p.cli)/\(id)"
        if byPerson { endedByCancel.insert(runKey) } else if !s.isActive || s == .queued { endedByCancel.remove(runKey) }
        // A new start: the id of the last deploy must not be the one a cancel goes to.
        if case .starting = s { items[p]![i].startedAt = Date(); items[p]![i].deployId = nil }
        // Queued again: an older start time must not become this deploy's duration.
        if case .queued = s { items[p]![i].startedAt = nil }
        var shipped: [ShippedPR]? = nil   // the waiting PRs this deploy took live, for the journal (Shipped.swift)
        if case .done = s, countsAsLive {
            // An older commit deployed on purpose (a chosen commit, "when CI is green") is what is
            // live; the branch head may still be waiting.
            let live = deployedSha ?? items[p]![i].headSha
            let behind = deployedSha.map { d in !(items[p]![i].headSha.map { $0.hasPrefix(d) || d.hasPrefix($0) } ?? true) } ?? false
            items[p]![i].lastSha = live
            items[p]![i].lastAt = Date(); items[p]![i].lastState = p == .vercel ? "READY" : "live"
            // The newest attempt is this one now, so the row no longer counts as failed.
            items[p]![i].latestState = items[p]![i].lastState; items[p]![i].latestSha = live
            items[p]![i].latestId = items[p]![i].deployId ?? items[p]![i].latestId
            if behind { items[p]![i].changed = true }
            else { shipped = items[p]![i].pendingList; items[p]![i].changed = false; items[p]![i].pendingCommits = 0; items[p]![i].pendingPRs = 0; items[p]![i].pendingList = nil }
        }
        let name = items[p]![i].name, rowKey = Self.key(items[p]![i])
        // Only a deploy that really started has a duration; a row that never left the queue has none.
        let took = was.isActive && was != .queued ? items[p]![i].startedAt.map { Date().timeIntervalSince($0) } : nil
        // The commit and deploy this row stands on, written with the entry so the history can say which.
        let entrySha = items[p]![i].lastSha ?? items[p]![i].headSha, entryId = items[p]![i].deployId ?? items[p]![i].latestId
        switch s {
        case .done:
            // Not live: a finished preview keeps its id, a rollback does not.
            let r = countsAsLive ? "live" : (items[p]![i].previewId != nil ? "preview" : "rollback")
            let why = countsAsLive ? forcedReasons.removeValue(forKey: Self.key(items[p]![i])) : nil
            Journal.append(JournalEntry(platform: p.rawValue, name: name, result: why == nil ? r : "forced", seconds: took,
                                        detail: why.map { L("Deployed inside the deploy window: ", "Im Deploy-Fenster deployt: ") + $0 },
                                        sha: entrySha, deployId: entryId).with(prs: shipped, repo: items[p]![i].repo))
        case .failed(let m):
            // The reason for forcing it inside the deploy window stays in the entry, though the deploy failed.
            let why = forcedReasons.removeValue(forKey: Self.key(items[p]![i]))
            let detail = why.map { L("Forced inside the deploy window (\($0)): ", "Im Deploy-Fenster erzwungen (\($0)): ") + m } ?? m
            Journal.append(JournalEntry(platform: p.rawValue, name: name, result: byPerson ? "cancelled" : "failed", seconds: took, detail: detail,
                                        sha: entrySha, deployId: entryId))
        case .skipped(let m): Journal.append(JournalEntry(platform: p.rawValue, name: name, result: "skipped", seconds: took, detail: m,
                                                                            sha: entrySha, deployId: entryId))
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
            if countsAsLive { say(L("\(name) is live", "\(name) ist live"), p.rawValue, ok: true, project: items[p]![i].name, key: Self.key(items[p]![i]), row: rowKey, silent: rang) }
            else if items[p]![i].previewId != nil { say(L("\(name): preview is ready", "\(name): Vorschau ist fertig"), p.rawValue, ok: true, project: items[p]![i].name, row: rowKey, silent: rang) }
            else { say(L("\(name) rolled back", "\(name) zurückgerollt"), p.rawValue, ok: true, project: items[p]![i].name, row: rowKey, silent: rang) }
        case .failed(let m):
            if byPerson { say(L("\(name) cancelled", "\(name) abgebrochen"), p.rawValue, ok: true, project: items[p]![i].name, row: rowKey, silent: rang) }
            else { say(L("\(name) failed", "\(name) fehlgeschlagen"), m, ok: false, project: items[p]![i].name, key: Self.key(items[p]![i]), row: rowKey, silent: rang) }
        case .skipped(let m): say(L("\(name) skipped", "\(name) übersprungen"), m, ok: true, project: items[p]![i].name, row: rowKey)
        default: break
        }
    }

    /// The end of a deploy: a Mac notification when the app is in the background, a line in the
    /// window in any case (the person may be looking at the other tab).
    struct Toast: Equatable {
        let id = UUID(); let text: String; let ok: Bool
        var undoLabel: String? = nil; var undo: (() -> Void)? = nil
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }
    /// One toast at a time. One with "Undo" is not pushed away by the next: those wait until it is gone.
    /// Another "Undo" waits too, so its button (a rollback's Cancel, say) is never lost.
    @Published var toast: Toast? {
        didSet {
            // A hover hold belongs to the toast it was on; SwiftUI may never say the pointer left.
            if toast != oldValue { toastHeld = false; toastReleasedAt = nil }
            if toast == nil, !toastQueue.isEmpty { let next = toastQueue.removeFirst(); DispatchQueue.main.async { self.show(next) } }
        }
    }
    private var toastQueue: [Toast] = []
    /// At most two plain toasts wait behind "Undo" (older news is in `messages` anyway); every "Undo" waits.
    nonisolated static func queued(_ q: [Toast], _ t: Toast) -> [Toast] {
        var q = q + [t]
        while q.filter({ $0.undo == nil }).count > 2, let k = q.firstIndex(where: { $0.undo == nil }) { q.remove(at: k) }
        return q
    }
    /// `logged`: `say` has written the line to the messages itself; any other toast leaves its trace
    /// here, so one that is pushed away by an "Undo" toast can still be read afterwards.
    func show(_ t: Toast, logged: Bool = false) {
        if !logged { log(Message(date: Date(), text: LogTools.maskSecrets(t.text), ok: t.ok)) }
        if let cur = toast, cur.undo != nil { toastQueue = Self.queued(toastQueue, t); return }
        toast = t
        // "Undo" gets longer to be reached.
        let secs: UInt64 = t.undo == nil ? 5 : 10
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
    /// The last messages, newest first, so a line that vanished after 5 seconds can still be read.
    /// `project` is the row's `Store.key` when the line is about one project: a click opens its log.
    struct Message: Identifiable, Codable {
        var id = UUID(); let date: Date; let text: String; let ok: Bool; var project: String? = nil
        init(date: Date, text: String, ok: Bool, project: String? = nil) { self.date = date; self.text = text; self.ok = ok; self.project = project }
        private enum CodingKeys: String, CodingKey { case date, text, ok, project }
    }
    /// Kept in Application Support, so the bell is not empty after an update or a language switch.
    /// At most 30, also for lines added without `say` (a rollback countdown).
    @Published var messages: [Message] = Store.readMessages() {
        didSet {
            if messages.count > Timing.messageLimit { messages = Array(messages.prefix(Timing.messageLimit)) }   // no second didSet: written below
            Self.writeMessages(messages)
        }
    }
    /// When the list of messages was last opened: failures after it are "unread" (the red number on "More").
    @Published var messagesSeenAt: Date = {
        let t = UserDefaults.standard.object(forKey: "messagesSeenAt") as? Double
        return t.map { Date(timeIntervalSince1970: $0) } ?? Date()
    }()
    nonisolated static func unreadFailures(_ messages: [Message], since: Date) -> Int { messages.filter { !$0.ok && $0.date > since }.count }
    var unreadFailures: Int { Self.unreadFailures(messages, since: messagesSeenAt) }
    func markMessagesSeen() {
        messagesSeenAt = Date()
        UserDefaults.standard.set(messagesSeenAt.timeIntervalSince1970, forKey: "messagesSeenAt")
    }
    nonisolated static var messagesURL: URL { AppDirs.support.appendingPathComponent("messages.json") }
    nonisolated static func readMessages() -> [Message] {
        guard let d = try? Data(contentsOf: messagesURL) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return Array(((try? dec.decode([Message].self, from: d)) ?? []).prefix(Timing.messageLimit))
    }
    /// In order: the newest list is the one that stays on disk.
    nonisolated private static let messageQueue = DispatchQueue(label: "app.deploycenter.messages", qos: .utility)
    /// Waits until every list handed to `writeMessages` is on disk (tests).
    nonisolated static func flushMessages() { messageQueue.sync {} }
    nonisolated static func writeMessages(_ list: [Message]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(list) else { return }
        messageQueue.async {
            try? PrivateFile.write(d, to: messagesURL)
        }
    }
    /// `rollBack`: production is live and broken, so the notification offers "Roll back …" (a failed
    /// build never replaced production: there it offers only the log). `row` (`Store.key`) ties the
    /// message to its row. Names scrubbed in demo mode: a Mac notification shows up in a screen recording too.
    private func say(_ title: String, _ body: String, ok: Bool, project: String? = nil, key: String? = nil, row: String? = nil,
                     rollBack: Bool = false, silent: Bool = false, undoLabel: String? = nil, undo: (() -> Void)? = nil) {
        let all = allItems
        // Platform error texts can carry keys: masked before they reach the notification, the toast, messages.json or the journal.
        let title = LogTools.maskSecrets(Demo.scrub(title, items: all)), body = LogTools.maskSecrets(Demo.scrub(body, items: all))
        // The project ran again: a second reminder of its last failure is no longer true.
        if let key { Notify.dropEscalations(key) }
        Notify.post(title, body, project: project, key: key, failed: !ok, rollBack: rollBack, silent: silent)
        if !ok, let key { TaskTriggers.failed(repo: item(key: key)?.repo) }
        show(Toast(text: title, ok: ok, undoLabel: undoLabel, undo: undo), logged: true)
        // With VoiceOver the toast is announced already; saying it twice would stutter.
        let spoken = UserDefaults.standard
        // Quiet hours hold the voice back like they hold the notifications.
        let hushed = Notify.quiet(hour: Calendar.current.component(.hour, from: Date()), from: spoken.integer(forKey: "quietFrom"), to: spoken.integer(forKey: "quietTo"))
        if spoken.bool(forKey: Speech.resultsKey), !NSWorkspace.shared.isVoiceOverEnabled, !hushed { Speech.say(title, priority: ok ? .low : .high) }
        log(Message(date: Date(), text: title + (body.isEmpty ? "" : " – " + body), ok: ok, project: row ?? key))
    }
    /// Newest first; `messages`' didSet keeps 30 and writes them to disk.
    private func log(_ m: Message) {
        messages.insert(m, at: 0)
    }

    /// GitHub's hourly budget for the gh login; the counts need it.
    struct Budget: Decodable { let remaining: Int; let limit: Int; let reset: Double }
    @Published var githubBudget: Budget?

    // MARK: The person's own marks: pinned, hidden, a note. Kept in this Mac's preferences.

    @Published var pinned: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "pinned") ?? [])
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? []) { didSet { waitingCache = [:] } }
    @Published var notes: [String: String] = (UserDefaults.standard.dictionary(forKey: "notes") as? [String: String]) ?? [:]
    static func key(_ i: Item) -> String { "\(i.platform.cli)/\(i.id)" }
    /// Every row of every platform, in one list. Use this instead of joining `items` by hand.
    var allItems: [Item] { allItemsCache }
    /// The row with this `Store.key`, if the lists hold it.
    func item(key: String) -> Item? {
        // "<cli>/<id>": only that platform's list is searched, nothing is joined.
        guard let slash = key.firstIndex(of: "/"), let p = Platform.allCases.first(where: { $0.cli == key[..<slash] }) else { return nil }
        let id = key[key.index(after: slash)...]
        return items[p]?.first { $0.id == id }
    }
    func isPinned(_ i: Item) -> Bool { pinned.contains(Self.key(i)) }
    func isHidden(_ i: Item) -> Bool { hidden.contains(Self.key(i)) }
    func note(_ i: Item) -> String? { notes[Self.key(i)] }
    /// What the person marked on these projects, as lines for the deploy question: "shop: critical",
    /// "shop: note – after the release mail". Led by a blank line; empty when nothing is marked.
    func confirmMarks(_ items: [Item]) -> String {
        let lines = items.flatMap { i -> [String] in
            var l: [String] = []
            if isCritical(i) { l.append("\(Demo.mask(i.name)): " + L("marked critical", "als kritisch markiert")) }
            if let n = note(i), !n.isEmpty { l.append("\(Demo.mask(i.name)): " + L("note", "Notiz") + " – " + n) }
            return l
        }
        return lines.isEmpty ? "" : "\n\n" + lines.joined(separator: "\n")
    }
    /// A colour of the person's choice per project (FEA-171), as a dot before the name. Kept on this Mac.
    nonisolated static let projectColorNames = ProjectColor.allCases.map(\.rawValue)
    @Published private(set) var projectColors: [String: String] = (UserDefaults.standard.dictionary(forKey: "projectColors") as? [String: String]) ?? [:]
    func projectColor(_ i: Item) -> String? { projectColors[Self.key(i)].flatMap { Self.projectColorNames.contains($0) ? $0 : nil } }
    func setProjectColor(_ i: Item, _ name: String?) {
        projectColors[Self.key(i)] = name.flatMap { Self.projectColorNames.contains($0) ? $0 : nil }
        UserDefaults.standard.set(projectColors, forKey: "projectColors")
    }
    func togglePin(_ i: Item) {
        if pinned.remove(Self.key(i)) == nil { pinned.insert(Self.key(i)) }
        UserDefaults.standard.set(Array(pinned), forKey: "pinned")
    }
    func toggleHidden(_ i: Item) {
        if hidden.remove(Self.key(i)) == nil { hidden.insert(Self.key(i)); items[i.platform]?.indices.forEach { j in
            if items[i.platform]![j].id == i.id { items[i.platform]![j].selected = false } } }
        UserDefaults.standard.set(Array(hidden), forKey: "hidden")
    }
    /// Hide with a way back: the toast offers "Undo" for a few seconds.
    func hideWithUndo(_ i: Item) {
        if !hidden.contains(Self.key(i)) { toggleHidden(i) }
        show(Toast(text: L("\(i.name) hidden", "\(i.name) ausgeblendet"), ok: true,
                   undoLabel: L("Undo", "Rückgängig"), undo: { [weak self] in self?.unhide(Self.key(i)) }))
    }
    func unhide(_ key: String) {
        hidden.remove(key); UserDefaults.standard.set(Array(hidden), forKey: "hidden")
    }
    func setNote(_ i: Item, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[Self.key(i)] = t.isEmpty ? nil : t
        UserDefaults.standard.set(notes, forKey: "notes")
    }

    // MARK: How many PRs waited, per day (the highest count seen that day), for 30 days.

    @Published var history: [String: Int] = (UserDefaults.standard.dictionary(forKey: "waitingHistory") as? [String: Int]) ?? [:]
    private func recordHistory() {
        let day = localDay()
        var next = history
        next[day] = max(next[day] ?? 0, waiting.prs)
        let keep = Set(next.keys.sorted().suffix(30))
        next = next.filter { keep.contains($0.key) }
        // Written only when something changed: a refresh every minute would rewrite the same numbers.
        guard next != history else { return }
        history = next
        UserDefaults.standard.set(history, forKey: "waitingHistory")
    }

    /// Set by the menu bar or a `deploycenter://select` link: the window shows exactly this project.
    @Published var pendingShow: ShowRequest?
    /// One project to show: `key` (`Store.key`) when it is known, else every project of that name.
    struct ShowRequest: Equatable { let name: String; let key: String? }
    /// What a link's `project=` value points at: `platform:name` or a bare name. A bare name on two
    /// platforms (or one not loaded yet) shows every project of that name. Nothing is ticked or started.
    nonisolated static func showRequest(_ value: String, items: [Item]) -> ShowRequest? {
        let v = value.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { return nil }
        var name = v, platform: String?
        if let c = v.firstIndex(of: ":"), Platform.allCases.contains(where: { $0.cli == v[..<c].lowercased() }) {
            platform = v[..<c].lowercased(); name = String(v[v.index(after: c)...])
        }
        let hits = items.filter { $0.name == name && (platform == nil || $0.platform.cli == platform) }
        return ShowRequest(name: name, key: hits.count == 1 ? "\(hits[0].platform.cli)/\(hits[0].id)" : nil)   // = Store.key
    }
    func show(_ i: Item) { pendingShow = ShowRequest(name: i.name, key: Self.key(i)) }
    /// A notification's "Show log" / "Roll back …": the key (Store.key) of the project, for the palette host.
    @Published var pendingLog: String?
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
    }
    private var queue: [Job] = [] { didSet { queueTextCache = [:] } }
    private var running = 0
    private var cancelled: Set<String> = []
    var maxParallel: Int { let n = UserDefaults.standard.integer(forKey: "maxParallel"); return n >= 1 ? n : 3 }

    func deploySelected(_ p: Platform, preview: Bool = false, force: String? = nil) {
        let chosen = selected(p).filter { !isHidden($0) }   // a hidden project never goes out with the others
        // A refusal keeps the ticks: nothing went out.
        guard namesTyped(chosen, preview: preview) else { return }
        let queued = enqueue(chosen.map { Job(item: $0, preview: preview, force: force) })
        // A refused start (observer mode, "may be building already") keeps its tick, so nothing is lost.
        // Rows already under way untick too: they are running, nothing is lost.
        for i in (items[p] ?? []).indices where queued.contains(Self.key(items[p]![i])) || items[p]![i].state.isActive { items[p]![i].selected = false }
    }

    /// Whether the deploy window (window.json) is closed now. Nil when the script could not say.
    func deployWindow() async -> WindowReply? {
        try? await Tool.json(["window", "--json"], as: WindowReply.self, timeout: 30)
    }

    /// One row. `force` (a reason) goes out inside a closed deploy window, as the footer's dialog does.
    func deployOne(_ item: Item, preview: Bool, sha: String? = nil, clearCache: Bool = false, force: String? = nil, windowChecked: Bool = false) {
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
            busyMessage = L("Checking the deploy window …", "Prüfe das Deploy-Fenster …")
            let window = await deployWindow()
            busyMessage = nil
            if let w = window, w.denied {
                say(L("Deploy window closed", "Deploy-Fenster geschlossen"),
                    (w.reason.map { $0 + " – " } ?? "") + L("To deploy anyway, tick the row and use Deploy below; it asks for a reason.",
                                                          "Um trotzdem zu deployen: Zeile anhaken und unten auf Deploy; dort mit Begründung."), ok: false)
                return
            }
            // The cheap check came first: nobody types a name and then hears the window is closed.
            guard namesTyped([item], preview: preview, sha: sha) else { return }
            enqueue([job])
        }
    }
    /// Rows whose deploy-window check from `deployOne` is still running.
    private var checkingDeploy: Set<String> = []
    /// Set by the palette: one project to deploy; the window asks about the deploy window like for a row.
    @Published var pendingDeploy: Item?

    /// Seconds between the click and the first build; in this time "cancel" in the row still costs nothing.
    var undoSeconds: Int { UserDefaults.standard.object(forKey: "undoSeconds") as? Int ?? 8 }
    private var batch: [(Platform, String)] = []

    /// Starts that got no answer in time, by row: they may be building anyway (see `deploy`).
    private var unsureStarts: [String: Date] = [:]
    private static let unsureWait: Double = Timing.unsureWait

    /// Observer mode: says so and is true; deploys and rollbacks then start nothing.
    private func refusedAsObserver() -> Bool {
        guard observer else { return false }
        say(L("Observer mode", "Beobachter-Modus"), L("This Mac only looks. Turn it off in Settings → Team.", "Dieser Mac schaut nur zu. Abschalten unter Einstellungen → Team."), ok: false)
        return true
    }

    /// Queues the jobs; returns the keys (`Store.key`) of the rows that were queued.
    @discardableResult
    func enqueue(_ jobs: [Job]) -> Set<String> {
        guard !refusedAsObserver() else { return [] }
        Notify.ask()
        var added = 0
        var queuedKeys: Set<String> = []
        for j in jobs where !(itemNow(j.item)?.state.isActive ?? false) {
            if let at = unsureStarts[Self.key(j.item)], Date().timeIntervalSince(at) < Self.unsureWait {
                let until = uiTime(at.addingTimeInterval(Self.unsureWait))
                say(L("\(j.item.name) may be building already", "\(j.item.name) baut vielleicht schon"),
                    L("The last start got no answer. Check the dashboard; a new start is possible from \(until).",
                      "Der letzte Start blieb ohne Antwort. Im Dashboard nachsehen; neu starten geht ab \(until)."), ok: false)
                continue
            }
            dropRollback(Self.key(j.item))
            set(j.item.platform, j.item.id, .queued)
            var j = j; j.readyAt = Date().addingTimeInterval(Double(undoSeconds))   // each job counts from its own click
            queue.append(j); batch.append((j.item.platform, j.item.id)); added += 1
            queuedKeys.insert(Self.key(j.item))
        }
        if added > 0, undoSeconds > 0 {
            let n = undoSeconds
            // More than one row: one click stops the whole run instead of one click per row.
            if added > 1 {
                let keys = queuedKeys
                show(Toast(text: L("Starting \(added) deploys in \(n) s", "\(added) Deploys starten in \(n) s"), ok: true,
                           undoLabel: L("Cancel all", "Alle abbrechen"),
                           undo: { [weak self] in
                               guard let self else { return }
                               for k in keys { if let i = self.item(key: k) { self.cancel(i) } }
                           }))
            } else {
                show(Toast(text: L("Starting in \(n) s – cancel in the row to stop", "Startet in \(n) s – in der Zeile abbrechen"), ok: true))
            }
            Task { try? await Task.sleep(nanoseconds: UInt64(n) * 1_000_000_000 + 300_000_000); pump() }
        }
        pump()
        return queuedKeys
    }

    /// Stops everything that is queued or building.
    func cancelAll() { for i in allItems where i.state.isActive { cancel(i) } }

    private func summarize() {
        defer { batch = [] }
        guard batch.count >= 2 else { return }
        let states = batch.compactMap { (p, id) in items[p]?.first(where: { $0.id == id }).map { ($0.state, endedByCancel.contains("\(p.cli)/\(id)")) } }
        let r = Self.summary(states)
        // The ones that failed (not stopped by the person) are named, and one click starts them again.
        let failedNow = batch.compactMap { (p, id) in
            items[p]?.first(where: { $0.id == id }).flatMap { i -> Item? in
                if case .failed = i.state, !endedByCancel.contains("\(p.cli)/\(id)") { return i } else { return nil }
            }
        }
        if failedNow.isEmpty {
            say(r.title, L("Deploy run finished", "Deploy-Lauf beendet"), ok: r.ok)
        } else {
            let names = failedNow.map(\.name).sorted().joined(separator: ", ")
            say(r.title, L("Failed: ", "Fehlgeschlagen: ") + names, ok: r.ok,
                undoLabel: observer ? nil : L("Try the failed again", "Fehlgeschlagene nochmal"),
                undo: observer ? nil : { [weak self] in
                    for i in failedNow { self?.deployOne(i, preview: false) }
                })
        }
    }
    /// "5 live, 1 failed, 3 skipped": every way a row of the run ended, so none is left out of the sum.
    nonisolated static func summary(_ states: [(RunState, cancelled: Bool)]) -> (title: String, ok: Bool) {
        var ok = 0, bad = 0, stopped = 0, skipped = 0
        for (s, byPerson) in states {
            switch s {
            case .done: ok += 1
            case .failed: if byPerson { stopped += 1 } else { bad += 1 }
            case .skipped: skipped += 1
            case .idle: if byPerson { stopped += 1 }   // stopped in the queue, before it started
            default: break
            }
        }
        var title = L("\(ok) live, \(bad) failed", "\(ok) live, \(bad) fehlgeschlagen")
        if skipped > 0 { title += L(", \(skipped) skipped", ", \(skipped) übersprungen") }
        if stopped > 0 { title += L(", \(stopped) cancelled", ", \(stopped) abgebrochen") }
        return (title, bad == 0)
    }

    private func itemNow(_ i: Item) -> Item? { items[i.platform]?.first { $0.id == i.id } }
    private func clearPreview(_ i: Item) {
        if let k = items[i.platform]?.firstIndex(where: { $0.id == i.id }) { items[i.platform]![k].previewId = nil }
    }

    private func pump() {
        while running < maxParallel, let k = queue.firstIndex(where: { $0.readyAt <= Date() && waitsFor($0) == nil }) {
            let job = queue.remove(at: k)
            running += 1
            Task { defer { running -= 1; pump() }; await deploy(job) }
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
            let hadRun = !batch.isEmpty
            summarize()
            // The row says "current" from what the app remembers; read what GitHub says now.
            if hadRun { Task { await autoRefresh() } }
        }
        holdAwake()
    }

    /// The Render service of the same repo that a Vercel frontend waits for (QueueBlock).
    private func waitsFor(_ job: Job) -> Item? {
        QueueBlock.backend(for: job.item, preview: job.preview, renders: items[.render] ?? [], queued: Set(queue.map { Self.key($0.item) }), batch: queueBatch)
    }
    /// The backend a queued row waits for, for its "Show … first" link.
    func blocker(_ i: Item) -> Item? { queue.first { Self.key($0.item) == Self.key(i) }.flatMap(waitsFor) }
    /// Render services started in the current run of the queue, so an old failure does not hold a frontend.
    private var queueBatch: Set<String> = [] { didSet { queueTextCache = [:] } }

    func cancel(_ item: Item) {
        if let k = queue.firstIndex(where: { Self.key($0.item) == Self.key(item) }) {
            queue.remove(at: k); set(item.platform, item.id, .idle, cancelled: true); pump(); return
        }
        guard let id = itemNow(item)?.deployId else {
            show(Toast(text: L("\(item.name) is still starting – try again in a moment", "\(item.name) startet noch – gleich nochmal versuchen"), ok: false))
            return
        }
        guard !cancelled.contains(Self.key(item)) else { return }
        // Following goes on until the platform says the deploy ended, so the row can never be
        // left "running" when the cancel fails or comes too late.
        cancelled.insert(Self.key(item))
        let before = itemNow(item)?.state
        set(item.platform, item.id, .running(L("cancelling", "wird abgebrochen")))
        Task {
            // `deploys <platform> cancel`: Vercel takes the deploy id alone, the others the project and the deploy.
            let args = item.platform == .vercel ? ["vercel", "cancel", id] : [item.platform.cli, "cancel", item.id, id]
            do { _ = try await Tool.run(args) }
            catch {
                cancelled.remove(Self.key(item))
                if let before, itemNow(item)?.state == .running(L("cancelling", "wird abgebrochen")) { set(item.platform, item.id, before) }
                say(L("Could not cancel \(item.name)", "\(item.name) ließ sich nicht abbrechen"), error.localizedDescription, ok: false, project: Self.key(item))
            }
        }
    }

    // MARK: The daily reminder: a notification at the chosen hour when something waits.
    // It reminds; it never deploys by itself.

    private func remindIfDue() {
        let d = UserDefaults.standard
        let hour = d.integer(forKey: "reminderHour")   // 0 = off
        // From the hour for three hours: a Mac started at 23:50 does not say "time for the daily deploy".
        let now = Calendar.current.component(.hour, from: Date())
        guard hour > 0, now >= hour, now < hour + 3 else { return }
        let today = localDay()
        guard d.string(forKey: "lastReminder") != today else { return }
        let w = waiting
        guard w.projects > 0 else { return }
        Notify.remind(L("Time for the daily deploy", "Zeit für den täglichen Deploy"), Self.reminderText(w)) { sent in
            if sent { UserDefaults.standard.set(today, forKey: "lastReminder") }
        }
    }

    /// "3 PRs in 2 projects wait to go live."; commits when no PR is counted.
    nonisolated static func reminderText(_ w: Waiting) -> String {
        let one = w.prs > 0 ? w.prs == 1 : w.commits == 1
        let what = w.prs > 0 ? L(plural(w.prs, "PR", "PRs"), plural(w.prs, "PR", "PRs"))
            : L(plural(w.commits, "commit", "commits"), plural(w.commits, "Commit", "Commits"))
        return L("\(what) in \(plural(w.projects, "project", "projects")) \(one ? "waits" : "wait") to go live.",
                 "\(what) in \(plural(w.projects, "Projekt", "Projekten")) \(one ? "wartet" : "warten") darauf, live zu gehen.")
    }

    /// The day's close (FEA-061) at the hour set, and on Mondays the week before (FEA-101); only
    /// when something ended. From the journal; nothing is sent anywhere.
    /// A refused or held-back notification (no permission, quiet hours) is tried again after a while,
    /// not at every refresh with the whole journal read again.
    private var summaryBlockedUntil = Date.distantPast
    private func summaryIfDue(now: Date = Date()) {
        guard now >= summaryBlockedUntil else { return }
        let d = UserDefaults.standard, cal = Calendar.current
        let hour = d.integer(forKey: "summaryHour")
        if hour > 0, cal.component(.hour, from: now) >= hour, d.string(forKey: "lastSummary") != localDay() {
            let day = localDay()
            let today = Journal.load(limit: .max).filter { cal.isDate($0.at, inSameDayAs: now) }
            if let line = JournalStats.summaryLine(today) {
                Notify.remind(L("Today", "Heute"), line, id: "day-summary") { [weak self] sent in
                    if sent { UserDefaults.standard.set(day, forKey: "lastSummary") } else { self?.summaryBlockedUntil = now.addingTimeInterval(900) }
                }
            } else { d.set(day, forKey: "lastSummary") }
        }
        // Monday from 9; a Mac that was off on Monday catches up on the next day it runs.
        let lastWeekly = d.string(forKey: "lastWeekly")
        let backToMonday = (cal.component(.weekday, from: now) + 5) % 7
        let thisMonday = localDay(cal.date(byAdding: .day, value: -backToMonday, to: now) ?? now)
        let weeklyDue = backToMonday == 0 || (lastWeekly.map { $0 < thisMonday } ?? false)
        if d.bool(forKey: "weeklySummary"), weeklyDue, cal.component(.hour, from: now) >= 9, lastWeekly != localDay() {
            let day = localDay()
            let all = Journal.load(limit: .max), start = cal.startOfDay(for: now)
            let week = JournalStats.periods(all, days: 7, now: start).recent
            if var line = JournalStats.summaryLine(week) {
                if let before = WeeklyCompare.beforeNote(all, now: start) { line += " (" + before + ")" }
                Notify.remind(L("Last week", "Letzte Woche"), line, id: "week-summary") { [weak self] sent in
                    if sent { UserDefaults.standard.set(day, forKey: "lastWeekly") } else { self?.summaryBlockedUntil = now.addingTimeInterval(900) }
                }
            } else { d.set(day, forKey: "lastWeekly") }
        }
    }

    // MARK: How long a build usually takes, per project (the last five)

    /// Read once; every row asks for it on each redraw.
    private lazy var durationsCache: [String: [Double]] = (UserDefaults.standard.dictionary(forKey: "durations") as? [String: [Double]]) ?? [:]
    private var durations: [String: [Double]] {
        get { durationsCache }
        set { durationsCache = newValue; queueTextCache = [:]; UserDefaults.standard.set(newValue, forKey: "durations") }
    }
    func usualMinutes(_ i: Item) -> Int? {
        guard let d = durations[Self.key(i)], !d.isEmpty else { return nil }
        return max(1, Int((d.reduce(0, +) / Double(d.count) / 60).rounded()))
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
        guard OwnerCheck.on else { rollbackNow(item); return }
        Task {
            guard await OwnerCheck.confirm(L("roll back \(item.name)", "\(item.name) zurückrollen")) else { return }
            rollbackNow(item)
        }
    }
    /// The rollback itself; the automatic one after a failed check does not wait for a person.
    func rollbackNow(_ item: Item) {
        guard !refusedAsObserver() else { return }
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
        Task {
            do {
                let r = try await Tool.json([p.cli, "rollback", item.id], as: Started.self, timeout: 300)
                unsureStarts[Self.key(item)] = nil
                if p == .vercel {
                    set(p, item.id, .done(item.link), countsAsLive: false); markBehind(p, item.id)
                    // The rolled-back production is checked like a Render rollback is (never rolled back again).
                    if let l = item.link { Task { await checkSite(item, Self.checkLinks(l, healthPaths(item)), mayRollBack: false) } }
                }
                else {
                    // Kept, so the rollback can be cancelled like a deploy.
                    if let k = items[p]?.firstIndex(where: { $0.id == item.id }) { items[p]![k].deployId = r.id }
                    set(p, item.id, .running(L("rolling back", "rollt zurück")))
                    try await follow(item, deployId: r.id, url: item.link, rolledBack: true)
                }
            } catch let e as ToolError where e.timedOut {
                unsureStarts[Self.key(item)] = Date()
                set(p, item.id, .failed(L("No answer from the rollback – it may have happened anyway. Check the dashboard.",
                                          "Keine Antwort beim Zurückrollen – es ist vielleicht trotzdem passiert. Im Dashboard nachsehen.")))
            } catch { set(p, item.id, .failed(error.localizedDescription)) }
        }
    }

    private func deploy(_ job: Job) async {
        let item = job.item, p = item.platform
        guard Self.safeArg(item.id) else { set(p, item.id, .failed(L("Not started: the name starts with \"-\"", "Nicht gestartet: der Name beginnt mit \"-\""))); return }
        if p == .render { queueBatch.insert(item.id) }
        set(p, item.id, .starting)
        cancelled.remove(Self.key(item))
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
            try await follow(item, deployId: started.id, url: started.url, preview: job.preview, sha: sha)
        } catch let e as ToolError where e.timedOut {
            // No answer is not "not started": a second click right away could pay for two builds.
            // A fresh list says whether a build is under way; the wait below holds either way.
            unsureStarts[Self.key(item)] = Date()
            await load(p, fresh: true)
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
                    set(p, item.id, .failed(L("Status not available – check the dashboard", "Status nicht abrufbar – im Dashboard nachsehen")))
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
        set(p, item.id, .failed(L("No result after 12 hours – check the dashboard", "Kein Ergebnis nach 12 Stunden – im Dashboard nachsehen")))
    }

    /// Seconds between status questions: every 6 s in the first two minutes and from a minute before
    /// the usual build time on (when it most likely ends), every 15 s in between. Each one starts bash and node.
    nonisolated static func pollSeconds(elapsed: TimeInterval, usualMinutes: Int?) -> Int {
        if elapsed < 120 { return 6 }
        if let u = usualMinutes, elapsed >= Double(u - 1) * 60 { return 6 }
        return 15
    }

    /// The wait between two status questions: the usual one, 30 s from the fifth miss in a row, a minute from the tenth.
    nonisolated static func backoffSeconds(base: Int, misses: Int) -> Int {
        misses >= 10 ? max(base, 60) : (misses >= 5 ? max(base, 30) : base)
    }

    /// The answer, or why there was none (an expired login is told apart from a network that is down).
    private func status(_ item: Item, _ deployId: String) async -> (reply: StatusReply?, error: Error?) {
        // `deploys <platform> status` (JSON for the app); never another platform's command.
        let args = item.platform == .vercel ? ["vercel", "status", deployId] : [item.platform.cli, "status", item.id, deployId]
        do { return (try await Tool.json(args, as: StatusReply.self, timeout: 60), nil) }
        catch { return (nil, error) }
    }

    /// One status answer applied to the row; true when the deploy ended.
    private func ended(_ item: Item, _ s: StatusReply, deployId: String, url: String?, preview: Bool, rolledBack: Bool, sha: String?, resumed: Bool = false, overdue: Bool = false) -> Bool {
        let p = item.platform
        let state = (s.state ?? "").lowercased()
        if state == "canceled", cancelled.remove(Self.key(item)) != nil {
            set(p, item.id, .failed(L("Cancelled", "Abgebrochen")), cancelled: true); return true
        }
        switch (p, state) {
        case (.vercel, "ready"), (.render, "live"):
            if preview {
                if let k = items[p]?.firstIndex(where: { $0.id == item.id }) { items[p]![k].previewId = deployId }
                set(p, item.id, .done(s.url ?? url), countsAsLive: false)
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
        case (.render, "succeeded"):
            // A cron job or a one-off run ended well: like "live", without a site to ask.
            if rolledBack { set(p, item.id, .done(nil), countsAsLive: false); markBehind(p, item.id) }
            else { if !resumed { recordDuration(item) }; set(p, item.id, .done(nil), deployedSha: sha) }
            return true
        case (.vercel, "canceled"):
            // Usually the project's "Ignored Build Step" decided nothing changed.
            set(p, item.id, .skipped(L("Skipped or canceled by Vercel (Ignored Build Step?)",
                                      "Von Vercel übersprungen oder abgebrochen (Ignored Build Step?)"))); return true
        case (.vercel, "error"), (.render, "build_failed"), (.render, "update_failed"),
             (.render, "canceled"), (.render, "pre_deploy_failed"), (.render, "deactivated"):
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
    /// "/health, api/ping" → ["/health", "/api/ping"]; empty parts and repeats dropped, at most five.
    nonisolated static func cleanPaths(_ text: String) -> [String] {
        var seen: Set<String> = []
        // A comma separates two paths only before a space, a slash, another comma or the end (and a line break always):
        // "/search?q=a,b" is one path.
        let marked = text.replacingOccurrences(of: #"\s*,(?=[\s/,]|$)|\n"#, with: "\u{1}", options: .regularExpression)
        return Array(marked.split(separator: "\u{1}").compactMap { cleanPath(String($0)) }.filter { seen.insert($0).inserted }.prefix(5))
    }
    /// The addresses to ask: the site itself when no path is set, else each path on it.
    nonisolated static func checkLinks(_ link: String, _ paths: [String]) -> [String] {
        guard !paths.isEmpty else { return [link] }
        // The paths go on the origin: a link with a path, query or fragment ("https://x.app/de?x=1") must not become "…/de?x=1/health".
        var base = link
        if var c = URLComponents(string: link), c.host != nil { c.path = ""; c.query = nil; c.fragment = nil; base = c.string ?? link }
        if base.hasSuffix("/") { base.removeLast() }
        return paths.map { base + $0 }
    }

    /// The site's certificate after going live (FEA-085): a word when it ends within two weeks,
    /// once a day per project. Platforms renew their own certificates; a custom one may not be.
    private func checkCertificate(_ item: Item, _ url: URL) async {
        guard url.scheme == "https", let end = await CertificateProbe.expiry(url) else { return }
        guard let days = Self.certificateWarning(expires: end) else { return }
        let d = UserDefaults.standard, k = "certWarned." + Self.key(item), today = localDay()
        guard d.string(forKey: k) != today else { return }
        d.set(today, forKey: k)
        say(days <= 0 ? L("\(item.name): the certificate has expired", "\(item.name): das Zertifikat ist abgelaufen")
                      : L("\(item.name): the certificate ends in \(days) \(days == 1 ? "day" : "days")", "\(item.name): das Zertifikat endet in \(days) \(days == 1 ? "Tag" : "Tagen")"),
            (url.host ?? "") + " – " + uiDate(end), ok: false)
    }
    /// Days left when they are 14 or fewer (0 or less: expired); nil otherwise.
    nonisolated static func certificateWarning(expires: Date, now: Date = Date()) -> Int? {
        let days = Int((expires.timeIntervalSince(now) / 86_400).rounded(.down))
        return days <= 14 ? days : nil
    }

    /// A text the page must contain after going live (FEA-091), per project; checked on the front
    /// page once every path answered. Missing text warns, it never rolls back: a changed wording is not an outage.
    private lazy var siteTexts: [String: String] = (UserDefaults.standard.dictionary(forKey: "siteTexts") as? [String: String]) ?? [:]
    func siteText(_ i: Item) -> String { siteTexts[Self.key(i)] ?? "" }
    func setSiteText(_ i: Item, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        siteTexts[Self.key(i)] = t.isEmpty ? nil : t
        UserDefaults.standard.set(siteTexts, forKey: "siteTexts")
    }
    /// Case and runs of spaces aside, as a person reads the page.
    nonisolated static func pageHas(_ body: String, _ text: String) -> Bool {
        func fold(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        let t = fold(text)
        return t.isEmpty || fold(body).contains(t)
    }
    /// The page's first 512 KB as text, nil when nothing answered.
    nonisolated private static func pageText(_ url: URL) async -> String? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("DeployCenter (post-deploy check)", forHTTPHeaderField: "User-Agent")
        guard let (bytes, _) = try? await probeSession.bytes(for: req, delegate: PublicRedirectDelegate()) else { return nil }
        defer { bytes.task.cancel() }
        var data = Data()
        var chunk = [UInt8](); chunk.reserveCapacity(4096)
        let limit = 512 * 1024
        do {
            for try await b in bytes {
                chunk.append(b)
                if chunk.count >= 4096 { data.append(contentsOf: chunk); chunk.removeAll(keepingCapacity: true) }
                if data.count + chunk.count >= limit { break }
            }
        } catch { return nil }
        data.append(contentsOf: chunk)
        return String(decoding: data.prefix(limit), as: UTF8.self)
    }
    /// "/health", with a leading slash; spaces and other characters a URL cannot hold are encoded,
    /// so the check after going live is not silently skipped.
    nonisolated static func cleanPath(_ path: String) -> String? {
        let t = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let slashed = t.hasPrefix("/") ? t : "/" + t
        // "/health?check=1": the query is not part of the path and must not become %3F.
        let parts = slashed.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        func enc(_ s: String, _ allowed: CharacterSet) -> String { s.removingPercentEncoding.flatMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) } ?? s }
        let path = enc(parts[0], .urlPathAllowed)
        guard parts.count > 1 else { return path }
        return path + "?" + enc(parts[1], .urlQueryAllowed)
    }

    /// What the check after going live makes of an answer.
    enum SiteVerdict: Equatable {
        case fine            // it answers (2xx/3xx), or answers but is protected or rate-limited
        case broken          // 5xx, or no answer while the network works: may roll back
        case unreachable     // no answer and this Mac seems offline: warn only, never roll back
        case odd             // another 4xx (a wrong path, say): warn only
    }
    /// `networkUp` is the answer of a second, well-known address when the site gave none.
    nonisolated static func siteVerdict(code: Int?, networkUp: Bool) -> SiteVerdict {
        guard let c = code else { return networkUp ? .broken : .unreachable }
        // 401/403: protected (Deployment Protection, a login). 429: bot protection or a rate limit.
        if c < 400 || c == 401 || c == 403 || c == 429 { return .fine }
        return c >= 500 ? .broken : .odd
    }

    /// A page that answered below 400 and now says 401/403: a wrong env variable or a WAF rule after the deploy.
    nonisolated static func accessLost(before: Int?, now: Int) -> Bool {
        guard let b = before, b < 400 else { return false }
        return now == 401 || now == 403
    }
    /// The last status code of each project's first address, this run only.
    private var lastCodes: [String: Int] = [:]
    private func noteAccessChange(_ item: Item, _ code: Int, url: URL) {
        let k = Self.key(item), seen = k + "|" + url.absoluteString   // per address: a new check path is no change
        defer { lastCodes[seen] = code }
        guard Self.accessLost(before: lastCodes[seen], now: code) else { return }
        say(L("\(item.name) now answers \(code)", "\(item.name) antwortet jetzt mit \(code)"),
            L("It answered fine before. Check the environment variables and any firewall or protection rule.",
              "Vorher antwortete die Seite normal. Umgebungsvariablen und Firewall- oder Schutzregeln prüfen."), ok: false,
            project: item.name, key: k)
    }

    /// No cache: the check must see what the site says now, not a stored answer.
    nonisolated private static let probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData; c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// The HTTP status of an address, nil when nothing answered.
    nonisolated private static func probe(_ url: URL, timeout: TimeInterval) async -> Int? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("DeployCenter (post-deploy check)", forHTTPHeaderField: "User-Agent")
        // Only the status is needed: stop reading once the headers are in.
        guard let (bytes, resp) = try? await probeSession.bytes(for: req, delegate: PublicRedirectDelegate()) else { return nil }
        bytes.task.cancel()
        return (resp as? HTTPURLResponse)?.statusCode
    }

    /// "Check the site now" from a row's menu: one request, the answer in a note. Looks only: it never rolls back.
    func checkSiteNow(_ item: Item) async {
        guard let link = item.link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let t0 = Date()
        let code = await Self.probe(url, timeout: 20)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        let name = Demo.mask(item.name)
        let fine = code != nil && Self.siteVerdict(code: code, networkUp: true) == .fine
        show(Toast(text: code.map { fine ? L("\(name) answers \($0) in \(ms) ms", "\(name) antwortet mit \($0) in \(ms) ms")
                                         : L("\(name) answers \($0)", "\(name) antwortet mit \($0)") }
                         ?? L("\(name) does not answer", "\(name) antwortet nicht"), ok: fine))
    }

    /// After going live: every address in turn; the first is timed and watched.
    private func checkSite(_ item: Item, _ links: [String], mayRollBack: Bool) async {
        var first: URL?
        for link in links {
            guard let url = URL(string: link) else { continue }
            // Every address is asked, also after one failed: its warning is its own.
            guard await checkSite(item, link, url, mayRollBack: mayRollBack, timed: first == nil) else { continue }
            if first == nil { first = url }
        }
        guard let url = first else { return }
        watch(item, url, mayRollBack: mayRollBack)
        await checkCertificate(item, url)
        // The text is a person's words on the front page, not in /health's JSON.
        let want = siteText(item)
        guard !want.isEmpty, let page = item.link.flatMap(URL.init(string:)),
              let body = await Self.pageText(page), !Self.pageHas(body, want) else { return }
        say(L("\(item.name) is live, but the page lacks its text", "\(item.name) ist live, aber der Seite fehlt ihr Text"),
            L("Not found: ", "Nicht gefunden: ") + "\u{201C}\(want)\u{201D} – " + page.absoluteString, ok: false,
            project: item.name, key: Self.key(item), rollBack: true)
    }

    /// One address: does it answer? A deploy can be "ready" and the page still broken. False when it
    /// warned or rolls back.
    private func checkSite(_ item: Item, _ link: String, _ url: URL, mayRollBack: Bool, timed: Bool) async -> Bool {
        let name = item.name
        var code: Int?
        // A fresh Render service can answer 502/503 for a few seconds: ask up to three times.
        for attempt in 0..<3 {
            let t0 = Date()
            code = await Self.probe(url, timeout: 20)
            if Self.siteVerdict(code: code, networkUp: true) == .fine {
                // Every address keeps its own last status; only the first is timed and watched.
                if let c = code { noteAccessChange(item, c, url: url) }
                if timed { noteResponseTime(item, Date().timeIntervalSince(t0)); SiteLog.note(Self.key(item), up: true) }
                return true
            }
            // A 4xx is an answer (a wrong path, say): asking again will not change it.
            if Self.siteVerdict(code: code, networkUp: true) == .odd { break }
            if attempt < 2 { try? await Task.sleep(nanoseconds: 6_000_000_000) }
        }
        // No answer at all: is it the site, or this Mac (offline, DNS, a VPN switching)? A second,
        // well-known address decides; production is never rolled back for the Mac's own network.
        var networkUp = true
        if code == nil { networkUp = await Self.networkUp() }
        let verdict = Self.siteVerdict(code: code, networkUp: networkUp)
        if verdict == .fine { return true }
        if verdict == .broken { SiteLog.note(Self.key(item), up: false) }
        // A 404 may only be a wrong path, so it is not rolled back.
        if verdict == .broken, mayRollBack, rollsBack(item) { countDownToRollback(item, link, code); return false }
        if verdict == .unreachable {
            say(L("\(name) is live, but this Mac cannot reach it", "\(name) ist live, aber dieser Mac erreicht die Seite nicht"),
                L("The network seems down here; nothing was rolled back. ", "Hier scheint das Netz weg; es wurde nichts zurückgerollt. ") + link, ok: false)
            return false
        }
        say(L("\(name) is live, but the site answers \(code.map(String.init) ?? "nothing")",
              "\(name) ist live, aber die Seite antwortet mit \(code.map(String.init) ?? "nichts")"), link, ok: false,
            project: name, key: Self.key(item), rollBack: verdict == .broken)   // a 404 may be a wrong path: no rollback offer
        return false
    }

    // MARK: After the first check: the answer time against the last deploy's, and a watch for a while

    /// Seconds the site took to answer after the last two deploys, per project (this run only).
    @Published private(set) var responseTimes: [String: [TimeInterval]] = [:]
    private func noteResponseTime(_ item: Item, _ t: TimeInterval) {
        let k = Self.key(item)
        // The median of the last five: one cold start right after a deploy is not "slower".
        let before = Self.median(responseTimes[k] ?? [])
        responseTimes[k] = Array(((responseTimes[k] ?? []) + [t]).suffix(5))
        if let b = before, Self.slower(before: b, after: t) {
            say(L("\(item.name) answers slower since this deploy", "\(item.name) antwortet seit diesem Deploy langsamer"),
                L("\(Int(b * 1000)) ms before, \(Int(t * 1000)) ms now", "vorher \(Int(b * 1000)) ms, jetzt \(Int(t * 1000)) ms"), ok: false)
        }
    }
    nonisolated static func median(_ v: [TimeInterval]) -> TimeInterval? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    /// Twice as slow and at least half a second more: worth a word, not every jitter.
    nonisolated static func slower(before: TimeInterval, after: TimeInterval) -> Bool { after > before * 2 && after - before > 0.5 }

    /// Settings → Deploy: ask the site again every minute for this long after it went live (0 = once).
    static var watchMinutes: Int { UserDefaults.standard.integer(forKey: "watchMinutes") }
    private var watches: [String: Task<Void, Never>] = [:]
    /// Two failed answers in a row count, one alone may be a blip.
    nonisolated static func watchFails(_ verdicts: [SiteVerdict]) -> Bool {
        verdicts.count >= 2 && verdicts.suffix(2).allSatisfy { $0 == .broken }
    }
    private func watch(_ item: Item, _ url: URL, mayRollBack: Bool, until resumeUntil: Date? = nil) {
        let minutes = Self.watchMinutes, key = Self.key(item)
        guard minutes > 0 else { return }
        watches[key]?.cancel()
        let deadline = resumeUntil ?? Date().addingTimeInterval(Double(minutes) * 60)
        // The end time is kept, so a restart of the app picks the watch up again (resumeWatches), without an automatic rollback.
        storeWatch(key, url: url, until: deadline)
        watches[key] = Task { [weak self] in
            var seen: [SiteVerdict] = []
            // Wall-clock deadline: a Mac that slept or a slow probe does not stretch the watch.
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // A new deploy of the row is checked on its own.
                if self.itemNow(item)?.state.isActive == true { self.endWatch(key); return }
                let code = await Self.probe(url, timeout: 20)
                let up = code != nil ? true : await Self.networkUp()
                let v = Self.siteVerdict(code: code, networkUp: up)
                if let c = code { self.noteAccessChange(item, c, url: url) }
                seen.append(v)
                if v == .fine || v == .broken { SiteLog.note(key, up: v == .fine) }
                guard Self.watchFails(seen) else { continue }
                self.endWatch(key)
                if mayRollBack, self.rollsBack(item) { self.countDownToRollback(item, url.absoluteString, code); return }
                self.say(L("\(item.name) stopped answering after the deploy", "\(item.name) antwortet nach dem Deploy nicht mehr richtig"),
                         url.absoluteString + " → " + (code.map(String.init) ?? L("no answer", "keine Antwort")), ok: false,
                         project: item.name, key: Self.key(item), rollBack: true)
                return
            }
            self?.endWatch(key)
        }
    }
    private static let watchStateKey = "watchState"
    private func storeWatch(_ key: String, url: URL, until: Date) {
        var d = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey) as? [String: [String: Double]]) ?? [:]
        d = d.filter { $0.value["until"] ?? 0 > Date().timeIntervalSince1970 }   // done ones go
        UserDefaults.standard.set(d.merging([key: ["until": until.timeIntervalSince1970]]) { _, n in n }, forKey: Self.watchStateKey)
        UserDefaults.standard.set((UserDefaults.standard.dictionary(forKey: Self.watchStateKey + "URL") ?? [:]).merging([key: url.absoluteString]) { _, n in n }, forKey: Self.watchStateKey + "URL")
    }
    private func endWatch(_ key: String) {
        watches[key] = nil
        var d = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey) as? [String: [String: Double]]) ?? [:]
        d[key] = nil; UserDefaults.standard.set(d, forKey: Self.watchStateKey)
    }
    /// After a start: watches that were running when the app ended go on until their end time. Never with an automatic rollback.
    private func resumeWatches() {
        let d = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey) as? [String: [String: Double]]) ?? [:]
        let urls = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey + "URL") as? [String: String]) ?? [:]
        for (key, v) in d {
            guard watches[key] == nil, let t = v["until"], t > Date().timeIntervalSince1970, let u = urls[key].flatMap(URL.init(string:)), let item = item(key: key), Self.watchMinutes > 0 else { continue }
            watch(item, u, mayRollBack: false, until: Date(timeIntervalSince1970: t))
        }
    }
    /// Is this Mac online? Asked of the system itself (no third-party server sees the address): a
    /// path monitor's first answer. When it gives none within two seconds, the Mac counts as online.
    nonisolated private static func networkUp() async -> Bool {
        await withCheckedContinuation { cont in
            let monitor = NWPathMonitor()
            let once = OnceFlag()
            monitor.pathUpdateHandler = { path in
                guard once.claim() else { return }
                monitor.cancel()
                cont.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue.global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                guard once.claim() else { return }
                monitor.cancel()
                cont.resume(returning: true)
            }
        }
    }
    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    // MARK: Roll back by itself when the check after going live fails (opt-in per project, in the details)

    @Published private(set) var autoRollback: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "autoRollback") ?? [])
    func rollsBack(_ i: Item) -> Bool { autoRollback.contains(Self.key(i)) }
    func setRollsBack(_ i: Item, _ on: Bool) {
        if on { autoRollback.insert(Self.key(i)) } else { autoRollback.remove(Self.key(i)) }
        UserDefaults.standard.set(Array(autoRollback), forKey: "autoRollback")
    }
    private var rollbackCountdowns: [String: Task<Void, Never>] = [:]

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
    static let rollbackSeconds = 10
    nonisolated static let rollbackPrefix = "rollback|"

    /// Ten seconds to say no, in a notification and a toast, then production goes back.
    private func countDownToRollback(_ item: Item, _ link: String, _ code: Int?) {
        let key = Self.key(item), id = Self.rollbackPrefix + key, n = Self.rollbackSeconds
        guard rollbackCountdowns[key] == nil else { return }
        let name = Demo.mask(item.name), shownLink = Demo.scrub(link, items: allItems)
        let title = L("\(name) fails its check – rolling back in \(n) s", "\(name) besteht den Check nicht – Zurückrollen in \(n) s")
        Notify.countdown(title, shownLink + " → " + (code.map(String.init) ?? L("no answer", "keine Antwort")), id: id)
        show(Toast(text: title, ok: false, undoLabel: L("Cancel", "Abbrechen"), undo: { [weak self] in self?.cancelRollback(key) }), logged: true)
        log(Message(date: Date(), text: title + " – " + shownLink, ok: false))
        defer { holdAwake() }
        let checkedId = itemNow(item)?.deployId
        rollbackCountdowns[key] = Task { [weak self] in
            defer { self?.holdAwake() }
            try? await Task.sleep(nanoseconds: UInt64(n) * 1_000_000_000)
            guard !Task.isCancelled, let self, self.rollbackCountdowns.removeValue(forKey: key) != nil else { return }
            Notify.remove(id)
            let now = self.itemNow(item)
            // A newer deploy (a fix) is queued, waiting or building, or already went out: it is not rolled back.
            let newer = self.queue.contains { Self.key($0.item) == Self.key(item) }
            guard Self.rollbackStillDue(now, checkedId: checkedId, newerQueued: newer) else {
                self.say(L("Rollback skipped", "Zurückrollen ausgelassen"),
                         L("A newer deploy of \(item.name) is under way or live.", "Ein neuerer Deploy von \(item.name) läuft oder ist live."), ok: true)
                return
            }
            // The automatic rollback does not wait for Touch ID: nobody may be at the Mac.
            self.rollbackNow(now ?? item)
        }
    }
    /// A new deploy of the row ends its countdown without a word: what goes out next is checked anew.
    private func dropRollback(_ key: String) {
        guard let t = rollbackCountdowns.removeValue(forKey: key) else { return }
        t.cancel(); Notify.remove(Self.rollbackPrefix + key); holdAwake()
    }

    /// The countdown's rollback only goes ahead while the deploy it checked is still the newest one.
    nonisolated static func rollbackStillDue(_ now: Item?, checkedId: String?, newerQueued: Bool) -> Bool {
        guard let now, !newerQueued, !now.state.isActive else { return false }
        return now.deployId == checkedId
    }
    func cancelRollback(_ key: String) {
        guard let t = rollbackCountdowns.removeValue(forKey: key) else { return }
        t.cancel(); Notify.remove(Self.rollbackPrefix + key); holdAwake()
        say(L("Rollback cancelled", "Zurückrollen abgebrochen"), L("The new deploy stays live.", "Der neue Deploy bleibt live."), ok: true)
    }

    // MARK: Updates come from Sparkle (SoftwareUpdate.swift); it asks this before it restarts the app.

    /// While deploys are queued or building: no App Nap (it stretches the status naps, "live" would come
    /// minutes late) and no idle sleep (the queue would stop in the middle). Ends with the last deploy.
    private var awake: NSObjectProtocol?
    private func holdAwake() {
        // The rollback countdown too: a nap would stretch it.
        let busy = deploysBusy || !rollbackCountdowns.isEmpty
        if busy, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                          reason: "Deploys are running")
        } else if !busy, let a = awake {
            ProcessInfo.processInfo.endActivity(a); awake = nil
        }
    }

    /// Deploys queued or building; an update waits for them instead of quitting in the middle.
    var deploysBusy: Bool { !queue.isEmpty || running > 0 || !rollbackCountdowns.isEmpty || allItems.contains { $0.state.isActive } }

    /// States the app knows; any other is shown as the platform sent it, and logged once.
    static var knownStates: Set<String> { DeployState.known }
    private static var loggedStates: Set<String> = []
    static func stateName(_ s: String) -> String { DeployState.running(s) }
}
