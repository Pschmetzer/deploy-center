// Deploy Center — The "Today" part of the widget snapshot: Claude Code sessions, today's deploys, pull requests
// and the Mac's load in one place. Everything comes from what the app already reads (desktop-sessions, sessions,
// prs, the perf guard, the journal); nothing new is started for it. Read-only.

import Combine
import Foundation

enum TodaySummary {
    /// The perf agent's memory figures (perf/status.json). PerfStatus does not decode them, so they are read here.
    struct Memory: Decodable, Equatable {
        struct Part: Decodable, Equatable { let totalMB: Int?; let freePct: Int? }
        let time: Int?
        let memory: Part?
        /// Whole GB, so the 30-second tick does not rewrite the snapshot for every few MB.
        var freeGB: Int? {
            guard let t = memory?.totalMB, let p = memory?.freePct, t > 0, p >= 0 else { return nil }
            return Int((Double(t) * Double(p) / 100 / 1024).rounded())
        }
    }

    /// A reading counts for three minutes (as the guard's own rule); older is unknown.
    static let fresh: TimeInterval = 180

    /// What the "Mac load" widget shows besides the level and the free memory.
    struct MacExtra: Equatable {
        var diskFreeGB: Int? = nil
        var thermal: String? = nil
        var checks: Int? = nil
        var checksCap: Int? = nil
        var brakeUntil: Date? = nil
        var swapUsedGB: Int? = nil
        var loadPerCore: Double? = nil
        var celsius: Int? = nil
        var history: [DeploySnapshot.Today.Mac.Step] = []
    }

    /// The thermal state as the snapshot names it.
    static func thermalName(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    /// The end of a pause of the load brake from perf/brake-paused-until (epoch seconds, as lib/perf.sh writes it);
    /// nil when there is none, it is unreadable or over.
    static func brakeUntil(_ text: String?, now: Date) -> Date? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), let s = Int(t), s > 0 else { return nil }
        let d = Date(timeIntervalSince1970: TimeInterval(s))
        return d > now ? d : nil
    }

    /// The disk and the heavy checks from a fresh guard reading, the thermal state and a pause of the brake.
    static func macExtra(perf: PerfStatus?, thermal: ProcessInfo.ThermalState, brakeFile: String?, now: Date,
                         celsius: Double? = nil, history: [DeploySnapshot.Today.Mac.Step] = []) -> MacExtra {
        MacExtra(diskFreeGB: perf?.disk?.freeGB.map { Int($0.rounded(.down)) }, thermal: thermalName(thermal),
                 checks: perf?.checks.running, checksCap: perf?.checks.cap, brakeUntil: brakeUntil(brakeFile, now: now),
                 swapUsedGB: perf.map { Int((Double($0.swap.usedMB) / 1024).rounded()) },
                 loadPerCore: perf.flatMap { $0.load.perCore > 0 ? ($0.load.perCore * 10).rounded() / 10 : nil }, celsius: celsius.map { Int($0.rounded()) }, history: history)
    }

    /// Deploys that ended on the day of `now`: live (also rollbacks and forced), and failed builds counted as the
    /// window's subtitle counts them (JournalStats.todaySummary: no PR merges, no double starts, once per commit).
    static func deploys(_ journal: [JournalEntry], now: Date, calendar: Calendar = .current) -> DeploySnapshot.Today.Deploys {
        let today = journal.filter { !$0.isHousekeeping && calendar.isDate($0.at, inSameDayAs: now) }
        return .init(live: today.filter { [.live, .rollback, .forced].contains($0.kind) }.count,
                     failed: JournalStats.todaySummary(journal, now: now, calendar: calendar).failedBuilds)
    }

    /// How long a session has sat still, short.
    static func age(hours: Int) -> String {
        if hours < 1 { return L("< 1 h", "< 1 Std.") }
        return hours < 48 ? L("\(hours) h", "\(hours) Std.") : L("\(hours / 24) d", "\(hours / 24) T.")
    }

    static func make(now: Date, calendar: Calendar = .current, desktop: DesktopSessionsSnapshot?, cloud: SessionsReport?,
                     prs: PRsReport?, level: String?, memory: Memory?, journal: [JournalEntry],
                     failed: [DeploySnapshot.Project], demo: Bool, extra: MacExtra = MacExtra(),
                     mask: (String) -> String = Demo.mask) -> DeploySnapshot.Today {
        typealias Item = DeploySnapshot.Today.Item
        var items: [Item] = failed.map { Item(kind: .failed, title: $0.name, detail: $0.platform) }

        var counts = DeploySnapshot.Today.Counts()
        counts.failed = failed.count
        var sessions: DeploySnapshot.Today.Sessions?
        if let d = desktop {
            let t = d.totals
            sessions = .init(running: t.running, waiting: t.waiting, done: t.done, stopped: t.stopped)
            // One row per title and account: three "Fix login" read as one "Fix login ×3", with the age of the oldest.
            var rows: [(kind: DeploySnapshot.Today.Item.Kind, name: String, account: String, count: Int, hours: Int?, ref: String?)] = []
            for a in d.accounts {
                let account = d.accounts.count > 1 ? (demo ? L("Account", "Konto") : a.label) : ""
                for s in a.sessions where s.state == "waiting" || s.state == "stopped" {
                    if s.state == "waiting" { counts.waiting += 1 }
                    else if (s.idleHours ?? 0) > DeploySnapshot.Today.Counts.oldHours { counts.old += 1 }
                    else { counts.stopped += 1 }
                    let name = mask(s.title.isEmpty ? s.folder : s.title)
                    let kind: DeploySnapshot.Today.Item.Kind = s.state == "waiting" ? .waiting : .stopped
                    if let i = rows.firstIndex(where: { $0.kind == kind && $0.name == name && $0.account == account }) {
                        rows[i].count += 1
                        // The row opens the one that waits longest.
                        if let h = s.idleHours, h > rows[i].hours ?? -1 { rows[i].hours = h; rows[i].ref = demo ? nil : s.id }
                    } else {
                        rows.append((kind, name, account, 1, s.idleHours, demo ? nil : s.id))
                    }
                }
            }
            items += rows.map { r in
                // The heading over the list already says who waits: the row says since when.
                let parts: [String?] = [r.kind == .stopped ? L("stopped", "stehen geblieben") : nil, r.hours.map { age(hours: $0) },
                                        r.account.isEmpty ? nil : r.account]
                let detail = parts.compactMap { $0 }.joined(separator: " · ")
                return Item(kind: r.kind, title: r.count > 1 ? "\(r.name) ×\(r.count)" : r.name, detail: detail.isEmpty ? L("waiting", "wartet") : detail, ref: r.ref)
            }
        }
        if let c = cloud {
            if sessions == nil { sessions = .init() }
            sessions?.cloudOpen = c.summary.open
            sessions?.cloudWaiting = c.summary.waiting
            sessions?.cloudStuck = c.summary.stuck
            for r in c.sessions where r.state == "waiting" || r.state == "stuck" {
                if r.state == "waiting" { counts.waiting += 1 }
                else if (r.idleMinutes ?? 0) > DeploySnapshot.Today.Counts.oldHours * 60 { counts.old += 1 }
                else { counts.stopped += 1 }
                let title = mask(r.title ?? r.branch), ref: String? = demo ? nil : r.id
                items.append(r.state == "waiting" ? Item(kind: .waiting, title: title, detail: L("cloud, waits on you", "Cloud, wartet auf dich"), ref: ref)
                                                  : Item(kind: .stuck, title: title, detail: L("cloud, idle \(r.idleMinutes ?? 0) min", "Cloud, seit \(r.idleMinutes ?? 0) Min. still"), ref: ref))
            }
        }

        var prRow: DeploySnapshot.Today.PRs?
        if let p = prs, let s = p.summary {
            prRow = .init(mergedToday: s.mergedToday ?? 0, conflicts: s.conflicts ?? (p.conflicts?.count ?? 0),
                          partial: (p.errors ?? []).isEmpty ? nil : true)
            counts.conflicts = p.conflicts?.count ?? 0
            for r in p.conflicts ?? [] {
                items.append(Item(kind: .conflict, title: "\(mask(r.repo))#\(r.pr)",
                                  detail: demo ? L("merge conflict", "Merge-Konflikt") : (r.title ?? L("merge conflict", "Merge-Konflikt"))))
            }
        }

        var mac: DeploySnapshot.Today.Mac?
        if let level, ["green", "yellow", "red"].contains(level) {
            mac = .init(level: level, freeGB: memory?.freeGB, diskFreeGB: extra.diskFreeGB, thermal: extra.thermal,
                        checks: extra.checks, checksCap: extra.checksCap, brakeUntil: extra.brakeUntil, swapUsedGB: extra.swapUsedGB,
                        loadPerCore: extra.loadPerCore, celsius: extra.celsius, history: extra.history.isEmpty ? nil : extra.history)
            if level == "red" {
                counts.mac = 1
                items.append(Item(kind: .mac, title: L("Mac is overloaded", "Mac ist überlastet"),
                                  detail: memory?.freeGB.map { L("\($0) GB free", "\($0) GB frei") } ?? L("load is red", "Last ist rot")))
            }
        }

        return .init(day: calendar.startOfDay(for: now), sessions: sessions, deploys: deploys(journal, now: now, calendar: calendar),
                     prs: prRow, mac: mac, attention: DeploySnapshot.Today.sorted(items), attentionTotal: items.count, counts: counts)
    }
}

extension Store {
    private static var todayWatch: AnyCancellable?
    private static var journalCache: (stamp: Date?, size: Int, entries: [JournalEntry])?
    private static var journalLoading = false

    /// The sources the "Today" widget shows change on their own clocks: write the snapshot after each (it is
    /// written only when its content changed).
    func watchToday() {
        guard Self.todayWatch == nil else { return }
        // Both answer from local files: the autopilot part of the snapshot stays fresh with the window closed.
        SpeedWatch.shared.start()
        ClaudeStateWatch.shared.start()
        // @Published sends before the value is set: the debounce on the main queue reads the new one.
        let changes: [AnyPublisher<Void, Never>] = [
            DesktopSessionsMonitor.shared.$snapshot.map { _ in () }.eraseToAnyPublisher(),
            SessionsWatch.shared.$report.map { _ in () }.eraseToAnyPublisher(),
            PRsWatch.shared.$report.map { _ in () }.eraseToAnyPublisher(),
            SessionControlStore.shared.$sessions.map { _ in () }.eraseToAnyPublisher(),
            PerfMonitor.shared.$status.map { _ in () }.eraseToAnyPublisher(),
            ClaudeStateWatch.shared.$plan.map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: Journal.didAppend).map { _ in () }.eraseToAnyPublisher(),
            SpeedWatch.shared.$status.map { _ in () }.eraseToAnyPublisher(),
            DiskModel.shared.$history.map { _ in () }.eraseToAnyPublisher(),
            $autofix.map { _ in () }.eraseToAnyPublisher(),
            $autofixRunning.map { _ in () }.eraseToAnyPublisher(),
            // The "Mac load" widget shows it: a Mac that runs hot is news before the next tick of the guard.
            NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).map { _ in () }.eraseToAnyPublisher(),
        ]
        Self.todayWatch = Publishers.MergeMany(changes)
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.writeSnapshot() } }
    }

    func makeToday(failed: [DeploySnapshot.Project], now: Date = Date()) -> DeploySnapshot.Today {
        let perf = PerfMonitor.shared.status
        let level = perf.flatMap { now.timeIntervalSince1970 - Double($0.time) < TodaySummary.fresh ? $0.level : nil }
        let memory = (try? Data(contentsOf: PerfMonitor.agentFile)).flatMap { try? JSONDecoder().decode(TodaySummary.Memory.self, from: $0) }
        let freshMemory = memory.flatMap { m in m.time.map { now.timeIntervalSince1970 - Double($0) < TodaySummary.fresh } ?? false ? m : nil }
        let freshPerf = perf.flatMap { now.timeIntervalSince1970 - Double($0.time) < TodaySummary.fresh ? $0 : nil }
        let brake = try? String(contentsOf: PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("brake-paused-until"), encoding: .utf8)
        let extra = TodaySummary.macExtra(perf: freshPerf, thermal: ProcessInfo.processInfo.thermalState, brakeFile: brake, now: now,
                                          celsius: PerfMonitor.shared.cpuCelsius, history: Self.macHistory(now))
        var today = TodaySummary.make(now: now, desktop: DesktopSessionsMonitor.shared.snapshot, cloud: SessionsWatch.shared.report,
                                 prs: PRsWatch.shared.report, level: level, memory: freshMemory, journal: todayJournal(),
                                 failed: failed, demo: Demo.on, extra: extra)
        let control = SessionControlStore.shared
        if control.loaded && control.failed == nil {
            let c = SessionControlText.widgetCounts(control.sessions)
            today.control = .init(stuck: c.stuck, asking: c.asking, waiting: c.waiting)
        }
        today.codex = InfoWatch.shared.open.map { .init(open: $0, high: InfoWatch.shared.high ?? 0) }
        today.claude = ClaudeStateWatch.shared.accounts(masked: Demo.on, mask: Demo.mask)
        return today
    }

    private static var historyCache: (end: Int, steps: [DeploySnapshot.Today.Mac.Step])?
    /// The widget's three hours, read again only when a new step of ten minutes is finished.
    private static func macHistory(_ now: Date) -> [DeploySnapshot.Today.Mac.Step] {
        let end = MacLoadHistory.end(now)
        if let c = historyCache, c.end == end { return c.steps }
        let minutes = (MacLoadHistory.count + 2) * MacLoadHistory.seconds / 60
        let steps = MacLoadHistory.steps(PerfHistory.load(minutes: minutes, now: now), now: now)
        historyCache = (end, steps)
        return steps
    }

    /// The journal's newest entries as last read. A changed file is read off the main thread; until that is
    /// done the last entries count, then the views and the widget snapshot are brought up to date.
    func todayJournal() -> [JournalEntry] {
        let attrs = try? FileManager.default.attributesOfItem(atPath: Journal.url.path)
        let stamp = attrs?[.modificationDate] as? Date, size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if let c = Self.journalCache, c.stamp == stamp, c.size == size { return c.entries }
        if !Self.journalLoading {
            Self.journalLoading = true
            Task { [weak self] in
                let entries = await Task.detached(priority: .utility) { Journal.load(limit: SearchJournal.limit) }.value
                // The stamp from before the read: a line written meanwhile makes the next call read again.
                Self.journalCache = (stamp, size, entries)
                Self.journalLoading = false
                self?.objectWillChange.send()
                self?.writeSnapshot()
            }
        }
        return Self.journalCache?.entries ?? []
    }

    /// False until the first read is done: a snapshot from before it would say nothing was deployed today.
    static var journalRead: Bool { journalCache != nil }
}
