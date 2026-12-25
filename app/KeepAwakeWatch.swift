// Deploy Center — what keeping awake watches besides the clock (KeepAwake.swift): Claude sessions at work, battery
// and heat, and the root watcher that turns sleep back on for a closed lid without a password window.

import Foundation
import IOKit
import IOKit.ps

extension KeepAwake {
    /// Since when no session has worked, and whether that ends the session (five minutes). A list that could not be
    /// read (`working` nil) counts as working.
    nonisolated static func quiet(since: Date?, working: Bool?, now: Date) -> (since: Date?, over: Bool) {
        guard working == false else { return (nil, false) }
        let from = since ?? now
        return (from, now.timeIntervalSince(from) >= 300)
    }

    /// "2 h 0 min", "1 min". Whole minutes, rounded up (the time shown moves every 30 s only, so seconds would jump);
    /// rounded before the split into hours, or 1:59:30 would read "1 h 0 min".
    nonisolated static func span(seconds: Int) -> String {
        let minutes = max(1, (seconds + 59) / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    /// Why the Mac must be let go now: the battery below 20 %, or too hot with the lid closed. Nil: carry on.
    enum Strain: Equatable { case battery, heat }
    nonisolated static func strain(onBattery: Bool, percent: Int?, thermal: ProcessInfo.ThermalState, lidClosed: Bool) -> Strain? {
        if onBattery, let percent, percent < 20 { return .battery }
        if lidClosed, thermal == .serious || thermal == .critical { return .heat }
        return nil
    }

    /// Charge of the built-in battery; nil without one.
    nonisolated static var batteryPercent: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return now * 100 / full
        }
        return nil
    }

    /// False on a Mac without a lid.
    nonisolated static var lidClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    /// While this file is there and the app runs, the watcher leaves sleep off.
    nonisolated static var lidFlag: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.deploycenter.mac/lid-awake").path
    }
    /// Runs as root: waits until the flag ($1) is gone or the app ($2) no longer runs, then turns sleep back on.
    /// No end time in it: a session can be extended.
    nonisolated static let lidWatcher = #"while [ -e "$1" ] && /bin/kill -0 "$2" 2>/dev/null; do /bin/sleep 2; done; /usr/bin/pmset -a disablesleep 0"#

    /// The AppleScript behind the password window. Turning sleep off starts the watcher in the same call; its output
    /// is dropped, or `do shell script` would wait for it to end.
    nonisolated static func lidScript(off: Bool, flag: String, pid: Int32) -> String {
        var sh = "/usr/bin/pmset -a disablesleep \(off ? 1 : 0)"
        if off {
            sh += " && { /bin/sh -c \(ChatGPTHandover.quoted(lidWatcher)) lid-watch \(ChatGPTHandover.quoted(flag)) \(pid) >/dev/null 2>&1 & }"
        }
        let escaped = sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }
}
