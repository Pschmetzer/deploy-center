// Deploy Center — How much less often the app polls while nobody needs fresh answers: in Low Power Mode, on battery
// while the app is in the background, and while the Mac is overloaded (the load brake is red). Each poll starts
// `deploys`, and most of them ask GitHub or a platform.

import AppKit
import IOKit.ps

enum PollPace {
    /// Set by Store while the screens are off: loops of their own (PRs, sessions, performance) rest then.
    @MainActor static var screensAsleep = false

    /// 1, 2 or 4: each of the three doubles the wait, at most four times as long.
    nonisolated static func factor(lowPower: Bool, onBattery: Bool, background: Bool, overloaded: Bool) -> Int {
        var f = 1
        if lowPower { f *= 2 }
        if onBattery && background { f *= 2 }
        if overloaded { f *= 2 }
        return min(f, 4)
    }

    /// The factor for this Mac now.
    @MainActor static var now: Int {
        let f = factor(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, onBattery: onBattery, background: !NSApp.isActive, overloaded: overloaded)
        return thermalDoubles(ProcessInfo.processInfo.thermalState) ? min(f * 2, 4) : f
    }

    /// The Mac is already hot (serious or critical): every poll of ours waits twice as long.
    nonisolated static func thermalDoubles(_ s: ProcessInfo.ThermalState) -> Bool { s == .serious || s == .critical }

    /// For a timer that fires every `every` seconds: run this tick, or wait for a later one? The first tick always runs.
    nonisolated static func due(last: Date?, every: TimeInterval, factor: Int, now: Date = Date()) -> Bool {
        guard let last else { return true }
        // A few seconds early counts: a timer does not fire to the second.
        return now.timeIntervalSince(last) >= every * Double(factor) - 5
    }

    /// The load brake is red, from a fresh reading (the agent writes one every 30 s; an old red one is no load now).
    @MainActor static var overloaded: Bool {
        PerfMonitor.shared.status.map { $0.level == "red" && Date().timeIntervalSince1970 - Double($0.time) < 180 } ?? false
    }

    /// True while the Mac runs on its battery (no charger). False on a desktop Mac and when macOS cannot tell.
    static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == "Battery Power"   // kIOPMBatteryPowerKey
    }
}

/// The main refresh: its interval stretched by PollPace (and by a low GitHub budget), and the refresh when the window
/// comes to the front.
extension Store {
    /// The interval, longer while nobody needs the lists that fresh (each refresh starts `deploys` several times and
    /// costs GitHub calls): see `refreshMinutes(base:…)`.
    var effectiveRefreshMinutes: Int {
        Self.refreshMinutes(base: refreshMinutes, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                            onBattery: PollPace.onBattery, background: !NSApp.isActive, overloaded: PollPace.overloaded, budgetLow: githubBudgetLow)
    }
    /// Less than a tenth of GitHub's hourly budget is left.
    var githubBudgetLow: Bool {
        githubBudget.map { $0.limit > 0 && Double($0.remaining) < Double($0.limit) * 0.1 } ?? false
    }
    /// "Saving energy: reload every 30 min (on battery)" while the lists are read less often than set; nil otherwise.
    var saverNote: String? {
        let m = effectiveRefreshMinutes
        guard m > refreshMinutes else { return nil }
        var why: [String] = []
        if ProcessInfo.processInfo.isLowPowerModeEnabled { why.append(L("Low Power Mode", "Stromsparmodus")) }
        if PollPace.onBattery && !NSApp.isActive { why.append(L("on battery", "im Akkubetrieb")) }
        if PollPace.overloaded { why.append(L("the Mac is busy", "der Mac ist ausgelastet")) }
        if let b = githubBudget, b.limit > 0, Double(b.remaining) < Double(b.limit) * 0.1 { why.append(L("little GitHub budget left", "wenig GitHub-Budget übrig")) }
        let reason = why.isEmpty ? "" : " (" + why.joined(separator: ", ") + ")"
        return L("Reloading less often: every \(m) min", "Lädt seltener: alle \(m) Min.") + reason
    }
    /// Doubled in Low Power Mode, on battery while the app is in the background, while the Mac is overloaded (the load
    /// brake is red) and while less than a tenth of GitHub's hourly budget is left; at most four times the setting.
    nonisolated static func refreshMinutes(base: Int, lowPower: Bool, onBattery: Bool, background: Bool, overloaded: Bool, budgetLow: Bool) -> Int {
        let f = PollPace.factor(lowPower: lowPower, onBattery: onBattery, background: background, overloaded: overloaded) * (budgetLow ? 2 : 1)
        return base * min(f, 4)
    }
    /// The window came to the front: a refresh when the last one is older than `Timing.frontRefreshAfter`.
    nonisolated static func frontRefreshDue(since last: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(last) >= Timing.frontRefreshAfter
    }
}

extension PollPace {
    /// Returns when the app is in the front: waits for `didBecomeActive` instead of looking once a second.
    /// A 30 s look in between covers an activation that came while the wait was starting.
    @MainActor static func waitUntilActive() async {
        while !NSApp.isActive && !Task.isCancelled {
            await withTaskGroup(of: Void.self) { g in
                g.addTask { for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) { return } }
                g.addTask { try? await Task.sleep(nanoseconds: 30_000_000_000) }
                await g.next(); g.cancelAll()
            }
        }
    }
}
