// Deploy Center — Writes the small snapshot the widgets read (App Group container).
// Without an App Group (the plain build) nothing is written and nothing changes.

import Foundation
import WidgetKit

extension Store {
    private static var lastSnapshot: DeploySnapshot?
    private static var writeFailed = false
    /// Watches only the demo switch (KVO on its key), not every write to the defaults.
    private static var demoWatch: NSKeyValueObservation?

    /// A deploy starting or ending: the widget follows within a second, not at the next reload of a list. Several changes in one second make one write.
    func scheduleSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.writeSnapshot() }
        }
    }

    /// Called after every reload of a list and of the costs. Cheap: a few KB, only when something changed.
    func writeSnapshot() {
        guard let url = DeploySnapshot.groupURL else { return }
        if Self.demoWatch == nil {
            // Demo mode masks names in the snapshot too: the widget cannot read the app's settings.
            Self.demoWatch = UserDefaults.standard.observe(\.demoMode, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.writeSnapshot() } }
            }
        }
        watchToday()
        // Free space for the autopilot part: the disk model's own timer only runs once a disk view was open.
        DiskModel.shared.poll()
        var snap = makeSnapshot()
        // The first read of the journal is under way; it writes the snapshot when it is done.
        guard Self.journalRead else { return }
        // Load and temperature only when they moved: else every reading would reload the widgets.
        let mac = MacLoadHistory.calmed(snap.today?.mac, last: Self.lastSnapshot?.today?.mac)
        snap.today?.mac = mac
        snap.validUntil = Self.vouched(copyFrom: snapshotReads().copyFrom)
        AutopilotPhone.push(snap.autopilot)
        PhoneFeedPhone.pushIfDue()
        if Self.validTimer == nil {
            Self.validTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.writeSnapshot() }
            }
        }
        // Nothing new: the file is written again only to move "valid until" on; the widgets reload, so their timelines know the new time.
        var extendOnly = false
        if let last = Self.lastSnapshot, last.sameContent(as: snap) {
            guard Self.writesAgain(last: last.validUntil, new: snap.validUntil) else { return }
            extendOnly = true
        }
        // Only the "Today" part changed (a session, the free memory): reload only that widget.
        let onlyToday = Self.lastSnapshot.map { var a = $0; a.today = snap.today; a.autopilot = snap.autopilot; return a.sameContent(as: snap) } ?? false
        guard let data = try? DeploySnapshot.encoder.encode(snap) else { return }
        Self.lastSnapshot = snap
        // The disk is written off the main thread, in order.
        Self.snapshotQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try PrivateFile.write(data, to: url)
                if onlyToday && !extendOnly {
                    WidgetCenter.shared.reloadTimelines(ofKind: DeploySnapshot.todayKind)
                    WidgetCenter.shared.reloadTimelines(ofKind: DeploySnapshot.macKind)
                    WidgetCenter.shared.reloadTimelines(ofKind: DeploySnapshot.backlogKind)
                    WidgetCenter.shared.reloadTimelines(ofKind: DeploySnapshot.codexKind)
                    WidgetCenter.shared.reloadTimelines(ofKind: DeploySnapshot.claudeKind)
                }
                else { WidgetCenter.shared.reloadAllTimelines() }
                if #available(macOS 26.0, *) { ControlCenter.shared.reloadControls(ofKind: DeploySnapshot.speedControlKind) }
                DispatchQueue.main.async { MainActor.assumeIsolated { Self.writeFailed = false } }
            } catch {
                Log.write("snapshot: \(error.localizedDescription)")
                let reason = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        Self.lastSnapshot = nil
                        // Said once per run of failures: the widgets show old numbers from now on.
                        if !Self.writeFailed {
                            // A line in the messages only: no alert that would break quiet hours.
                            let text = L("Widgets are not updated", "Widgets werden nicht aktualisiert") + " – " + reason
                            self?.log(Message(date: Date(), text: text, ok: false, project: nil))
                        }
                        Self.writeFailed = true
                    }
                }
            }
        }
    }
    /// How long a written snapshot counts: longer than the widgets' own half-hour reload, so a running app never looks gone.
    nonisolated static let validity: TimeInterval = 90 * 60
    private static var validTimer: Timer?
    nonisolated private static let snapshotQueue = DispatchQueue(label: "snapshot", qos: .utility)

    func makeSnapshot() -> DeploySnapshot {
        let w = waiting
        let all = allItems
        // No commit text: no widget shows it, so it is not written to the shared container (`message` stays nil).
        var rows: [DeploySnapshot.Project] = []
        let owners = Demo.on ? [:] : Owners.map(try? Data(contentsOf: QuitApps.configDir.appendingPathComponent("owners.json")))
        for i in all where i.deployable && !isHidden(i) {
            let status: DeploySnapshot.Project.Status
            if i.building || i.state.isActive { status = .building }
            else if i.failed { status = .failed }
            else if i.hasNewCommits && i.notShipping { status = .waiting }
            else { continue }
            var row = DeploySnapshot.Project(name: Demo.mask(i.name), platform: i.platform.rawValue, status: status,
                                             commits: i.pendingCommits ?? 0, prs: i.pendingPRs ?? 0,
                                             since: status == .waiting ? i.oldestPendingAt : (i.startedAt ?? i.lastAt),
                                             message: nil)
            if status == .failed {
                row.autofix = autofixOnIt(i)
                row.owner = Owners.owner(platform: i.platform.rawValue, name: i.name, in: owners)
            }
            rows.append(row)
        }
        let order: [DeploySnapshot.Project.Status: Int] = [.building: 0, .failed: 1, .waiting: 2]
        rows.sort { a, b in
            let oa: Int = order[a.status] ?? 3, ob: Int = order[b.status] ?? 3
            if oa != ob { return oa < ob }
            if a.prs != b.prs { return a.prs > b.prs }
            if a.commits != b.commits { return a.commits > b.commits }
            return a.name < b.name
        }
        let byPlatform = DeploySnapshot.platformCounts(rows) { name in
            let p = waiting(for: Platform.allCases.filter { $0.rawValue == name })
            return (p.projects, p.commits, p.prs)
        }
        let shown = Self.tenShown(rows) { $0.status == .failed }
        var snap = DeploySnapshot(at: Date(), demo: Demo.on, waitingProjects: w.projects, waitingCommits: w.commits,
                              waitingPRs: w.prs, building: rows.filter { $0.status == .building }.count,
                              failed: rows.filter { $0.status == .failed }.count, byPlatform: byPlatform, saving: snapshotSaving,
                              projects: shown, language: isGerman ? "de" : "en",
                              nextScheduled: Self.nextScheduled(german: isGerman),
                              today: makeToday(failed: rows.filter { $0.status == .failed }),
                              autopilot: makeAutopilot(), freezeUntil: DeployWindowConfig.load().closedUntil(), total: rows.count)
        // A list that was not read is unknown, never "nothing waits" (the same two fields as the iPhone's snapshot).
        let reads = snapshotReads()
        snap.unread = reads.unread.isEmpty ? nil : reads.unread
        snap.unknownOn = all.filter { $0.headUnknown && !isHidden($0) }.map(\.platform.rawValue) + reads.unread
        return snap
    }

    /// Until when a snapshot counts: from now, or from the time of the oldest old list it still shows.
    nonisolated static func vouched(copyFrom: Date?, now: Date = Date()) -> Date { (copyFrom ?? now).addingTimeInterval(validity) }
    /// The same picture is written again only when the last one runs out soon and the new time is later.
    nonisolated static func writesAgain(last: Date?, new: Date?, now: Date = Date()) -> Bool {
        let last = last ?? .distantPast
        return last.timeIntervalSince(now) < validity / 2 && (new ?? .distantPast) > last
    }

    /// The ten rows the widgets get, in the list's order. Failures have a place first: ten running builds
    /// must not leave the outage widgets with a count and no names.
    nonisolated static func tenShown<T>(_ rows: [T], failed: (T) -> Bool) -> [T] {
        let bad = Array(rows.indices.filter { failed(rows[$0]) }.prefix(10))
        let rest = rows.indices.filter { !failed(rows[$0]) }.prefix(10 - bad.count)
        return (bad + rest).sorted().map { rows[$0] }
    }

    /// The earlier of the daily deploy and the next one-time `deploys deploy-at`. Read only; this starts nothing.
    nonisolated static func nextScheduled(german: Bool, now: Date = Date(), home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                          env: [String: String] = ProcessInfo.processInfo.environment) -> DeploySnapshot.NextRun? {
        let config = env["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".config/deploys")
        return [dailyRun(german: german, now: now, home: home, env: env),
                plannedRun((try? Data(contentsOf: config.appendingPathComponent("deploy-at.json"))) ?? Data(), now: now)]
            .compactMap { $0 }.min { $0.at < $1.at }
    }

    /// The first of deploy-at.json's runs that is still ahead.
    nonisolated static func plannedRun(_ data: Data, now: Date = Date()) -> DeploySnapshot.NextRun? {
        let list = (try? JSONDecoder().decode([PlannedDeploy].self, from: data)) ?? []
        guard let p = list.filter({ $0.at > now.timeIntervalSince1970 }).min(by: { $0.at < $1.at }) else { return nil }
        return .init(name: Demo.mask(p.name), platform: Platform.allCases.first { $0.cli == p.platform }?.rawValue ?? p.platform,
                     at: Date(timeIntervalSince1970: p.at))
    }

    /// The daily deploy (`deploys schedule daily`): its file and its launchd job.
    nonisolated private static func dailyRun(german: Bool, now: Date, home: URL, env: [String: String]) -> DeploySnapshot.NextRun? {
        let config = env["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".config/deploys")
        let launch = env["DEPLOYS_LAUNCH_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent("Library/LaunchAgents")
        guard FileManager.default.fileExists(atPath: launch.appendingPathComponent("app.deploycenter.daily.plist").path),
              let data = try? Data(contentsOf: config.appendingPathComponent("schedule.json")),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let daily = obj["daily"] as? [String: Any], let at = daily["at"] as? String,
              let when = DeploySnapshot.nextDaily(at: at, weekdaysOnly: (daily["weekdays"] as? Bool) ?? false, after: now) else { return nil }
        return .init(name: german ? "Täglicher Deploy" : "Daily deploy", platform: "", at: when)
    }

    /// The app's own sum (Costs.saving, with the kept baseline and the same day), so the widget
    /// and the window never disagree.
    private var snapshotSaving: DeploySnapshot.Saving? {
        guard let s = costs?.saving(today: CostsSheet.today()) else { return nil }
        return DeploySnapshot.Saving(before: s.before, after: s.after)
    }

    /// The saving a month for the iPhone (LinkedKeys.savingPerMonth): whole dollars, nil under one.
    var savingPerMonth: Double? {
        guard let s = costs?.saving(today: CostsSheet.today()) else { return nil }
        let v = ((s.before - s.after) * 30).rounded()
        return v >= 1 ? v : nil
    }
}

extension DeploySnapshot {
    /// Everything but `at`: a new language or platform split must reach the widgets too.
    /// A copy of every field (the "Today" part too), so a new field cannot be forgotten here.
    func sameContent(as o: DeploySnapshot) -> Bool { var c = o; c.at = at; c.validUntil = validUntil; return c == self }
}

extension UserDefaults {
    /// For KVO: the defaults key "demoMode" (Demo.on).
    @objc dynamic var demoMode: Bool { bool(forKey: "demoMode") }
}

/// Handoff with the iPhone app: the project open in the details, as "Vercel/<id>" (the iPhone's key).
/// Receiving needs the type in Info.plist (NSUserActivityTypes); it only shows the project, never deploys.
enum Handoff {
    static let type = "app.deploycenter.project"
    static func key(_ i: Item) -> String { i.platform.rawValue + "/" + i.id }
    /// The project a handed-off key names, if this Mac lists it.
    static func item(for key: String, in items: [Item]) -> Item? { items.first { Self.key($0) == key } }
}
