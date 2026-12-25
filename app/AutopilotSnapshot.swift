// Deploy Center — the autopilot part of the widgets' snapshot: speed mode, pull request backlog, disk and the
// Claude account limit. Only reads what the app's watchers already have; starts nothing.

import Foundation

extension Store {
    /// A failed build an autofix is already working on; nil when not known.
    func autofixOnIt(_ i: Item) -> Bool? {
        if autofixBusy(i) { return true }
        if case .fixing? = autofixState(i) { return true }
        return nil
    }

    func makeAutopilot(now: Date = Date()) -> DeploySnapshot.Autopilot? {
        let speed = SpeedWatch.shared.readError == nil ? SpeedWatch.shared.status : nil
        let prs = PRsWatch.shared.fetchError == nil ? PRsWatch.shared.report : nil
        let disk = DiskModel.shared
        var a = AutopilotSummary.make(now: now, speed: speed, prs: prs, freeBytes: disk.freeBytes, fullInDays: disk.history?.daysUntilFull)
        // Demo mode shows made-up numbers elsewhere; real counts and the account limit stay out.
        guard !Demo.on else { return nil }
        a.trend = AutopilotSummary.trend(open: a.openPRs, now: now)
        a.risks = RiskShare.risks(allItems.filter { !isHidden($0) })
        a.autofixing = RiskShare.autofixing(allItems.filter { !isHidden($0) && $0.failed && autofixOnIt($0) == true })
        return a
    }
}

/// Hands the autopilot state to the iPhone through iCloud Keychain, when the iPhone link is on. At most every
/// ten minutes and only when it changed: every write syncs to every device.
@MainActor enum AutopilotPhone {
    private static var sent: DeploySnapshot.Autopilot?
    private static var sentAt = Date.distantPast
    private static let queue = DispatchQueue(label: "autopilot-phone", qos: .utility)
    static func forget() { sent = nil; sentAt = .distantPast }

    static func push(_ state: DeploySnapshot.Autopilot?, now: Date = Date()) {
        // The waiting checks are only counted when something may go out.
        guard var state, UserDefaults.standard.bool(forKey: "phoneLink"), PhoneLink.group != nil, now.timeIntervalSince(sentAt) >= 600 else { return }
        state.mac = mac(PerfMonitor.shared.status, waiting: PerfQueue.count(), now: now)
        guard due(state, sent: sent, at: sentAt, now: now) else { return }
        let out = state
        sent = state; sentAt = now
        queue.async {
            guard UserDefaults.standard.bool(forKey: "phoneLink") else { return }   // switched off meanwhile
            let s = PhoneLink.writeAutopilot(.init(at: now, autopilot: out, mac: Host.current().localizedName))
            if s != errSecSuccess { Log.write("phone link: autopilot write \(s)") }
        }
    }
    /// The level of a fresh reading and the checks that wait; nil without one, so the iPhone says "unknown", not "green".
    nonisolated static func mac(_ s: PerfStatus?, waiting: Int, now: Date) -> DeploySnapshot.MacState? {
        PerfHealth.of(s, now: now).known.map { .init(level: $0.rawValue, waitingChecks: waiting) }
    }
    /// The trend and the free space alone are no news; unchanged numbers are sent again after an hour, so "as of" stays true.
    nonisolated static func due(_ state: DeploySnapshot.Autopilot, sent: DeploySnapshot.Autopilot?, at: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        guard age >= 600 else { return false }
        var a = state, b = sent
        a.trend = nil; b?.trend = nil; a.diskFreeGB = nil; b?.diskFreeGB = nil
        return a != b || age >= 3600
    }
}

enum AutopilotSummary {
    static func make(now: Date, speed: SpeedStatus?, prs: PRsReport?, freeBytes: Int64?, fullInDays: Int?,
                     calendar: Calendar = .current) -> DeploySnapshot.Autopilot {
        var a = DeploySnapshot.Autopilot(day: calendar.startOfDay(for: now))
        a.speedOn = speed?.on
        a.speedActive = speed?.active
        a.openPRs = prs?.summary?.open
        a.conflicts = prs?.summary?.conflicts
        a.mergedToday = prs?.summary?.mergedToday
        // Whole GB, as in the Mac load part: a finer number would reload the widgets all the time.
        a.diskFreeGB = freeBytes.map { Int($0 / 1_000_000_000) }
        a.diskFullInDays = fullInDays
        if let c = prs?.claude, c.signedIn == true, let down = c.down {
            a.claudeLimited = down
            if down, let r = c.limit?.resetsAt, r > 0 { a.claudeResetsAt = Date(timeIntervalSince1970: r) }
        }
        return a
    }

    private static let key = "autopilotTrend"
    /// The open pull requests, one value an hour, the last 24; the newest hour's value follows the current one.
    static func trend(open: Int?, now: Date, defaults: UserDefaults = .standard) -> [Int]? {
        var hours = defaults.array(forKey: key) as? [[Int]] ?? []
        if let open {
            let hour = Int(now.timeIntervalSince1970 / 3600)
            if hours.last?.first == hour { hours[hours.count - 1] = [hour, open] } else { hours.append([hour, open]) }
            hours = Array(hours.suffix(24))
            defaults.set(hours, forKey: key)
        }
        let values = hours.compactMap { $0.count == 2 ? $0[1] : nil }
        return values.count > 1 ? values : nil
    }
}
