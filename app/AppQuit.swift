import AppKit
import SwiftUI

/// Quitting apps the person picked when the Mac is full (docs/PERF.md, "Quitting apps"). Off unless switched on in
/// Settings → General; perf.json "quitApps": {"enabled", "apps": [bundle ids], "idleMin": 30, "helpers": false, "loadPerCore": 1.0,
/// "neverQuitOnLoad": [bundle ids]}.
/// Also when the load per core stays at "loadPerCore" or more (0: off) for 5 minutes: then only idle apps that use
/// CPU, busiest first, and never one on "neverQuitOnLoad" (apps whose work in the background is their purpose).
/// Only while the Mac is red with memory pressure for 5 minutes (dev-server and Docker shedding, lib/perfshed.sh, had
/// their turn), one app at a time, biggest first, at most one every 2 minutes; only apps in the background that were
/// not active for idleMin minutes. Only `terminate()`, the same as ⌘Q: an app with unsaved documents asks and stays
/// open, and is left alone until the pressure is over. Never force. With "helpers", windowless helper processes that
/// the app started from its own bundle (taken before the quit, pid and start time) get a TERM. The app does this, not the launchd agent: it knows which app is in front and when
/// each was active, and needs no Apple Events permission. Without the app running nothing is quit.
struct QuitAppsConfig: Equatable {
    var enabled = false
    var apps: [String] = []
    var idleMin = 30
    var helpers = false
    var loadPerCore = 1.0
    /// Never offered in "Relieve the Mac" (app/Relief.swift), bundle ids; the person edits it there.
    var neverSuggest: [String] = []
    var neverQuitOnLoad: [String] = []
}

enum QuitApps {
    /// Never quit, whatever perf.json says: Claude, terminals, Xcode, the Simulator, Finder, Deploy Center, the system.
    static let never: Set<String> = ["com.anthropic.claudefordesktop", "com.apple.Terminal", "com.googlecode.iterm2",
                                     "com.apple.dt.Xcode", "com.apple.iphonesimulator", "com.apple.finder",
                                     "com.apple.loginwindow", "com.apple.dock", "com.apple.systemuiserver",
                                     "com.apple.controlcenter", "com.apple.systempreferences",
                                     // Calls and meetings, VPNs, password managers, sync and backup, recording: quitting these costs more than it frees.
                                     "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.tinyspeck.slackmacgap", "com.apple.FaceTime",
                                     "com.cisco.webexmeetingsapp", "com.hnc.Discord",
                                     "io.tailscale.ipn.macos", "com.tailscale.ipn.macsys", "com.wireguard.macos", "net.mullvad.vpn", "com.nordvpn.macos",
                                     "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "org.keepassxc.keepassxc",
                                     "com.getdropbox.dropbox", "com.backblaze.bzbmenu", "com.apple.TimeMachine", "com.apple.backup.launcher",
                                     "com.apple.QuickTimePlayerX", "com.obsproject.obs-studio", "com.apple.PhotoBooth",
                                     // More terminals and editors (a running command or unsaved work), and the container engines: quitting
                                     // Docker Desktop or OrbStack stops every container.
                                     "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty", "co.zeit.hyper", "org.tabby",
                                     "com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "dev.zed.Zed", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                                     "com.docker.docker", "dev.orbstack.OrbStack", "com.electron.orbstack", "com.github.abiosoft.colima"]
    /// Not in the "not needed" suggestion (they may still be picked by hand).
    static let notSuggested: Set<String> = ["com.google.Chrome"]

    /// An app that asks for the microphone or camera may be in a call or recording right now: never suggested (it may
    /// still be picked by hand). Read from its Info.plist, since macOS does not say which app is using them.
    static func usesMicOrCamera(_ bundlePath: String) -> Bool {
        guard !bundlePath.isEmpty, let b = Bundle(path: bundlePath) else { return false }
        return b.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil || b.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    static func allowed(_ id: String) -> Bool {
        !never.contains(id) && !id.hasPrefix("com.anthropic.") && !id.hasPrefix("app.deploycenter.")
            && !id.hasPrefix("dev.warp.") && !id.hasPrefix("com.mitchellh.ghostty")
    }

    static var configDir: URL {
        ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")
    }
    static var confFile: URL { configDir.appendingPathComponent("perf.json") }

    static func load() -> QuitAppsConfig {
        guard let d = try? Data(contentsOf: confFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let q = o["quitApps"] as? [String: Any] else { return QuitAppsConfig() }
        var c = QuitAppsConfig()
        c.enabled = q["enabled"] as? Bool ?? false
        c.apps = (q["apps"] as? [String] ?? []).filter(allowed)
        c.idleMin = max(5, q["idleMin"] as? Int ?? 30)
        c.helpers = q["helpers"] as? Bool ?? false
        c.loadPerCore = max(0, (q["loadPerCore"] as? NSNumber)?.doubleValue ?? 1.0)
        c.neverSuggest = q["neverSuggest"] as? [String] ?? []
        c.neverQuitOnLoad = q["neverQuitOnLoad"] as? [String] ?? []
        return c
    }

    /// Writes "quitApps" into perf.json and keeps every other key. A perf.json that exists but cannot be read
    /// (a typo) is left alone: writing would drop every other setting in it. False then and when writing failed.
    @discardableResult
    static func save(_ c: QuitAppsConfig, to file: URL = confFile) -> Bool {
        var o: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: file.path) {
            guard let d = try? Data(contentsOf: file), let x = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
            o = x
        }
        o["quitApps"] = ["enabled": c.enabled, "apps": c.apps.filter(allowed), "idleMin": c.idleMin, "helpers": c.helpers,
                         "loadPerCore": c.loadPerCore, "neverSuggest": c.neverSuggest,
                         "neverQuitOnLoad": c.neverQuitOnLoad]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return false }
        return (try? PrivateFile.write(d, to: file)) != nil
    }

    /// The name of an app that is not running; its bundle id only when macOS does not know it.
    static func appName(_ id: String) -> String {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: u.path)
    }

    static func helpersStopped(_ n: Int) -> String {
        n == 1 ? L("1 helper stopped", "1 Helfer beendet") : L("\(n) helpers stopped", "\(n) Helfer beendet")
    }

    /// RSS in MB of each pid with everything below it (one ps). Shared pages count twice: enough to sort by.
    static func treeMB(_ pids: [pid_t]) -> [pid_t: Int] { treeUsage(pids).mb }

    /// A `ps` or `launchctl` that does not answer (a stuck system) is ended after `seconds`, so the reading cannot wait for ever.
    static func stopAfter(_ p: Process, seconds: Double = 10) {
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if p.isRunning { p.terminate() } }
    }

    /// The CPU percent of each process with everything below it.
    static func treeCPU(_ pids: [pid_t]) -> [pid_t: Double] { treeUsage(pids).cpu }

    /// Memory (MB) and CPU percent of each pid with everything below it, from one `ps` call.
    static func treeUsage(_ pids: [pid_t]) -> (mb: [pid_t: Int], cpu: [pid_t: Double]) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-axo", "pid=,ppid=,rss=,%cpu="]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return ([:], [:]) }
        stopAfter(p)
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        var kids: [pid_t: [pid_t]] = [:], rss: [pid_t: Double] = [:], cpu: [pid_t: Double] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 4, let pid = pid_t(f[0]), let pp = pid_t(f[1]),
                  let r = Double(f[2].replacingOccurrences(of: ",", with: ".")),
                  let c = Double(f[3].replacingOccurrences(of: ",", with: ".")) else { continue }
            kids[pp, default: []].append(pid); rss[pid] = r; cpu[pid] = c
        }
        func sum(_ x: pid_t, _ depth: Int, _ col: [pid_t: Double]) -> Double {
            depth > 40 ? 0 : (col[x] ?? 0) + (kids[x] ?? []).reduce(0) { $0 + sum($1, depth + 1, col) }
        }
        var outMB: [pid_t: Int] = [:], outCPU: [pid_t: Double] = [:]
        for x in pids { outMB[x] = Int(sum(x, 0, rss)) / 1024; outCPU[x] = sum(x, 0, cpu) }
        return (outMB, outCPU)
    }

    /// This user's processes: pid → (parent, start time as ps prints it, executable path).
    static func processes() -> [pid_t: (ppid: pid_t, start: String, exe: String)] {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-U", String(getuid()), "-o", "pid=,ppid=,lstart=,comm="]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [:] }
        stopAfter(p)
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        var out: [pid_t: (ppid: pid_t, start: String, exe: String)] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            // pid ppid Www Mmm dd hh:mm:ss yyyy /path/with spaces
            let f = line.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true)
            guard f.count == 8, let pid = pid_t(f[0]), let pp = pid_t(f[1]) else { continue }
            out[pid] = (pp, f[2...6].joined(separator: " "), String(f[7]))
        }
        return out
    }

    /// The helpers that belong to a running app: its descendants whose executable lies in its bundle, with their
    /// start times. Taken right before the quit, so later only these very processes can be stopped.
    static func family(of app: pid_t, bundle: URL) -> [pid_t: UInt64] {
        // libproc, no `ps`: this runs on the main thread right before the quit, on a Mac short of memory.
        let path = bundle.standardizedFileURL.path + "/"
        var pids = [pid_t](repeating: 0, count: Int(max(proc_listallpids(nil, 0), 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var exe = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var out: [pid_t: UInt64] = [:]
        for pid in pids.prefix(Int(max(count, 0))) where pid > 0 && pid != app {
            guard proc_pidpath(pid, &exe, UInt32(exe.count)) > 0, String(cString: exe).hasPrefix(path) else { continue }
            var q = parent(pid), hops = 0
            while q > 1 && q != app && hops < 40 { q = parent(q); hops += 1 }
            if q == app, let t = Tool.startTime(pid) { out[pid] = t }
        }
        return out
    }

    private static func parent(_ pid: pid_t) -> pid_t {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? pid_t(info.pbi_ppid) : 0
    }

    /// Of an app's family (taken before the quit), the windowless helpers still running after it: the same process
    /// (pid and start time), not a login item, XPC service or launchd job, owning no window and not a regular app.
    /// Only for apps in /Applications or ~/Applications; any list that cannot be read stops nothing.
    static func helpers(of bundle: URL, family: [pid_t: UInt64]) -> [(pid: pid_t, start: UInt64)] {
        let path = bundle.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard !family.isEmpty, path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") else { return [] }
        guard let jobs = launchdPids() else { return [] }
        guard let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let windowOwners = Set(info.compactMap { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value })
        let now = processes()
        return family.compactMap { pid, start in
            guard let x = now[pid], Tool.startTime(pid) == start, x.exe.hasPrefix(path + "/"),
                  !x.exe.contains("/Contents/Library/LoginItems/"), !x.exe.contains("/Contents/XPCServices/"),
                  !jobs.contains(pid), !windowOwners.contains(pid), pid != getpid() else { return nil }
            if let ra = NSRunningApplication(processIdentifier: pid), ra.activationPolicy == .regular { return nil }
            return (pid, start)
        }
    }

    private static func launchdPids() -> Set<pid_t>? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = ["list"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        stopAfter(p)
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0, !data.isEmpty else { return nil }
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0.split(separator: "\t").first ?? "") })
    }
}

/// A running app as the settings and the plan show it.
struct RunningAppInfo: Identifiable, Equatable {
    let id: String          // bundle id
    let name: String
    let mb: Int
    let idleMin: Int
    let front: Bool
    var pid: pid_t = 0
    var path: String = ""
    var cpu: Double = 0
}

@MainActor
final class AppQuitter: ObservableObject {
    static let shared = AppQuitter()
    @Published private(set) var apps: [RunningAppInfo] = []
    @Published var config = QuitApps.load()
    /// Set when the last change could not be written into perf.json.
    @Published private(set) var saveFailed = false

    private let started = Date()
    /// Per app instance (pid), so a relaunched app starts afresh.
    private var lastActive: [pid_t: Date] = [:]
    private var firstSeen: [pid_t: Date] = [:]
    private var tightSince: Date?
    private var busySince: Date?
    private var keptOpen: Set<String> = []
    private typealias Pending = (app: NSRunningApplication, id: String, name: String, mb: Int, at: Date, family: [pid_t: UInt64])
    /// Apps asked to quit and not gone yet: the automatic quit asks one at a time, a click in "Relieve the Mac" may add more.
    private var pending: [Pending] = []
    private var lastQuit = Date.distantPast
    private var observing = false
    /// Settings → General is on screen: the app list stays fresh then, even with the switch off.
    var settingsOpen = false
    private var lastPlan: Data?
    private var idlePlanWritten = false

    /// When each app was last in front: its deactivation (or activation) time. Unknown means "since Deploy Center
    /// started", so nothing is quit before idleMin after a restart.
    func start() {
        guard !observing else { return }
        observing = true
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { n in
                guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = a.processIdentifier
                MainActor.assumeIsolated { AppQuitter.shared.lastActive[pid] = Date() }
            }
        }
    }

    func save() {
        saveFailed = !QuitApps.save(config)
        // A refused save: the next tick reads the file again, so what is shown is what is in it.
        if saveFailed { confStamp = nil }
    }

    /// perf.json's change time and size at the last read: unchanged, it is not read again.
    private var confStamp: String?

    private func reloadConfig() {
        let a = try? FileManager.default.attributesOfItem(atPath: QuitApps.confFile.path)
        let when = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        // The file number too: a save writes a new file and moves it over, so a change of the same size in the same second still shows.
        let stamp = "\(when)/\((a?[.size] as? NSNumber)?.intValue ?? -1)/\((a?[.systemFileNumber] as? NSNumber)?.intValue ?? 0)"
        guard stamp != confStamp else { return }
        // A file that cannot be read now is asked again at the next tick: permissions do not change the stamp.
        confStamp = a != nil && !FileManager.default.isReadableFile(atPath: QuitApps.confFile.path) ? nil : stamp
        config = QuitApps.load()
    }

    /// The running regular apps with their memory, biggest first.
    func refreshApps() async {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
        let pids = running.map(\.processIdentifier)
        let (mb, cpu) = await Task.detached { QuitApps.treeUsage(pids) }.value
        let now = Date()
        let list = running.map { a -> RunningAppInfo in
            let id = a.bundleIdentifier ?? ""
            let pid = a.processIdentifier
            if firstSeen[pid] == nil { firstSeen[pid] = now }
            // Never used since: idle from its own launch (or first sighting), and never before Deploy Center started.
            let born = max(a.launchDate ?? firstSeen[pid] ?? now, started)
            let last = a.isActive ? now : max(lastActive[pid] ?? born, born)
            return RunningAppInfo(id: id, name: a.localizedName ?? id, mb: mb[a.processIdentifier] ?? 0,
                                  idleMin: Int(now.timeIntervalSince(last) / 60), front: a.isActive,
                                  pid: pid, path: a.bundleURL?.path ?? "", cpu: cpu[pid] ?? 0)
        }.sorted { $0.mb > $1.mb }
        let alive = Set(pids)
        lastActive = lastActive.filter { alive.contains($0.key) }; firstSeen = firstSeen.filter { alive.contains($0.key) }
        if list != apps { apps = list }
    }

    /// The apps the "not needed" suggestion offers: running, allowed, not suggested against, not picked yet.
    var suggestion: [RunningAppInfo] {
        apps.filter { QuitApps.allowed($0.id) && !QuitApps.notSuggested.contains($0.id) && !config.apps.contains($0.id)
                      && !config.neverSuggest.contains($0.id) && !QuitApps.usesMicOrCamera($0.path) }
    }

    /// The candidates now, biggest first.
    func candidates() -> [RunningAppInfo] {
        apps.filter { config.apps.contains($0.id) && QuitApps.allowed($0.id) && !$0.front && !keptOpen.contains($0.id) && $0.idleMin >= config.idleMin }
    }

    /// The load over the last minute per core.
    static func loadPerCore() -> Double {
        var l = [Double](repeating: 0, count: 3)
        guard getloadavg(&l, 3) > 0 else { return 0 }
        return l[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    }

    /// Under load alone an app that uses no CPU frees nothing: only those from 3 %, busiest first. Pure.
    static func busiest(_ c: [RunningAppInfo], never: [String] = []) -> [RunningAppInfo] {
        c.filter { $0.cpu >= 3 && !never.contains($0.id) }.sorted { $0.cpu > $1.cpu }
    }

    /// Every 30 s from PerfMonitor.refresh.
    func tick(level: String, memoryTight: Bool) async {
        start()
        reloadConfig()
        // Off and nobody looks: no ps, no plan every 30 s. One last plan says "off".
        if !config.enabled && !settingsOpen {
            tightSince = nil; busySince = nil; keptOpen = []
            if !idlePlanWritten { idlePlanWritten = true; writePlan(pressed: false) }
            return
        }
        idlePlanWritten = false
        await refreshApps()
        let now = Date()
        let pressed = level == "red" && memoryTight
        if pressed { tightSince = tightSince ?? now } else { tightSince = nil }
        let busy = config.loadPerCore > 0 && Self.loadPerCore() >= config.loadPerCore
        if busy { busySince = busySince ?? now } else { busySince = nil }
        if !pressed && !busy { keptOpen = [] }
        for p in pending {
            if p.app.isTerminated {
                finish(p)
            } else if now.timeIntervalSince(p.at) >= 30 {
                keptOpen.insert(p.id); pending.removeAll { $0.app == p.app }
                Self.log("quit: \(p.name) stayed open (unsaved documents?); left alone until the pressure is over")
            }
        }
        writePlan(pressed: pressed || busy)
        guard config.enabled, pending.isEmpty, now.timeIntervalSince(lastQuit) >= 120 else { return }
        if pressed, let since = tightSince, now.timeIntervalSince(since) >= 300, shedSettled(now), let c = candidates().first {
            if quitNow(c, why: "red with memory pressure for \(Int(now.timeIntervalSince(since) / 60)) min") { lastQuit = now }
        } else if busy, let since = busySince, now.timeIntervalSince(since) >= 300, let c = Self.busiest(candidates(), never: config.neverQuitOnLoad).first {
            if quitNow(c, why: "load per core over \(config.loadPerCore) for \(Int(now.timeIntervalSince(since) / 60)) min") { lastQuit = now }
        }
    }

    /// Ask one app to quit, like ⌘Q: the automatic quit and a click in "Relieve the Mac" both come here. Never the app
    /// in front, never one on the never list; an app with unsaved documents asks and stays open. False when it was not asked.
    @discardableResult
    func quitNow(_ c: RunningAppInfo, why: String) -> Bool {
        guard QuitApps.allowed(c.id), !pending.contains(where: { $0.id == c.id }),
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == c.id && !$0.isActive }) else { return false }
        Self.log("quit: asking \(c.name) to quit (\(why), idle \(c.idleMin) min, about \(c.mb) MB)")
        let fam = (config.helpers ? app.bundleURL.map { QuitApps.family(of: app.processIdentifier, bundle: $0) } : nil) ?? [:]
        if app.terminate() { pending.append((app, c.id, c.name, c.mb, Date(), fam)); return true }
        keptOpen.insert(c.id)
        return false
    }

    /// A shedding pass that just ran gets 90 s to show its effect (perf/shed-done, lib/perfshed.sh).
    private func shedSettled(_ now: Date) -> Bool {
        let f = PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("shed-done")
        // No pass (or none in this pressure phase): no quit. Needs shedding on (deploys perf install --shed --yes).
        guard let m = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date,
              let since = tightSince, m >= since else { return false }
        return now.timeIntervalSince(m) >= 90
    }

    private func finish(_ p: Pending) {
        pending.removeAll { $0.app == p.app }
        let wantHelpers = config.helpers, url = p.app.bundleURL, family = p.family
        // The helper search runs ps and the signals need the start time again: not on the main thread.
        Task {
            let stopped: Int = await Task.detached(priority: .utility) {
                guard wantHelpers, let url else { return 0 }
                let pids = QuitApps.helpers(of: url, family: family)
                // the start time (microseconds) once more right before the signal: a reused pid is skipped
                for h in pids where Tool.startTime(h.pid) == h.start { kill(h.pid, SIGTERM) }
                return pids.count
            }.value
            self.announce(p, helpers: stopped)
        }
    }

    private func announce(_ p: Pending, helpers n: Int) {
        let extra = n > 0 ? ", " + QuitApps.helpersStopped(n) : ""
        let gb = PerfText.gb(p.mb)
        Self.log("quit: \(p.name) quit, about \(p.mb) MB\(extra)")
        Notify.post(L("Quit \(p.name) to relieve the Mac", "\(p.name) beendet, um den Mac zu entlasten"),
                    L("About \(gb) freed\(extra). The Mac was overloaded.", "Etwa \(gb) frei\(extra). Der Mac war überlastet."))
        Journal.append(JournalEntry(platform: "local", name: p.name, result: "shed", seconds: nil,
                                    detail: L("Quit while the Mac was overloaded (like ⌘Q), about \(gb)\(extra)", "Bei überlastetem Mac beendet (wie ⌘Q), etwa \(gb)\(extra)")))
    }

    /// perf/quit-plan.json: what would be quit now, for `deploys perf clean`. No window titles, only app names.
    private func writePlan(pressed: Bool) {
        let c = candidates()
        let o: [String: Any] = ["time": Int(Date().timeIntervalSince1970), "enabled": config.enabled, "pressed": pressed,
                                "pressedMin": tightSince.map { Int(Date().timeIntervalSince($0) / 60) } ?? 0,
                                "candidates": c.map { ["bundleId": $0.id, "name": $0.name, "mb": $0.mb, "idleMin": $0.idleMin] }]
        let f = PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("quit-plan.json")
        // Only when the content changed (the time and the minutes alone do not count): not a write every 30 s.
        var same = o; same["time"] = 0; same["pressedMin"] = 0
        guard let key = try? JSONSerialization.data(withJSONObject: same, options: [.sortedKeys]), key != lastPlan,
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        lastPlan = key
        try? PrivateFile.write(d, to: f)
    }

    /// One formatter for every line (DateFormatter is thread-safe, and costly to make).
    private static let logStamp: DateFormatter = {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX"); return df
    }()
    static func log(_ s: String) {
        let f = PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("clean.log")
        let line = Data((logStamp.string(from: Date()) + " " + s + "\n").utf8)
        // Over 256 KB: the old log moves to clean.log.1 (one generation), a new one starts.
        if let size = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? Int, size > 256 * 1024 {
            let old = f.appendingPathExtension("1")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: f, to: old)
        }
        if let h = try? FileHandle(forWritingTo: f) {
            defer { try? h.close() }
            do { try h.seekToEnd(); try h.write(contentsOf: line) } catch { /* a full disk must not stop the app */ }
        } else { try? PrivateFile.write(line, to: f) }
    }
}

/// Settings → General: which apps may be quit when the Mac is full.
struct QuitAppsSettings: View {
    @ObservedObject var q = AppQuitter.shared

    var body: some View {
        Toggle(L("Quit apps I picked when the Mac is overloaded", "Ausgewählte Apps beenden, wenn der Mac überlastet ist"), isOn: $q.config.enabled)
            .onChange(of: q.config.enabled) { _, _ in q.save() }
            .task { q.settingsOpen = true; await q.refreshApps() }
            .onDisappear { q.settingsOpen = false }
            .explained(L("When red with memory pressure or with a high load for 5 minutes: only apps in the background, not used for a while, one at a time. Like ⌘Q: an app with unsaved documents stays open.",
                    "Bei Rot mit Speicherdruck oder hoher Last seit 5 Minuten: nur Apps im Hintergrund, die eine Weile nicht benutzt wurden, eine nach der anderen. Wie ⌘Q: eine App mit ungesicherten Dokumenten bleibt offen."))
        if q.saveFailed {
            ErrorText(L("Not saved: perf.json cannot be read (a typo?). It was left unchanged; fix it in ~/.config/deploys.",
                        "Nicht gespeichert: perf.json ist nicht lesbar (Tippfehler?). Die Datei bleibt unverändert; in ~/.config/deploys berichtigen."))
        }
        if q.config.enabled {
            Stepper(value: $q.config.idleMin, in: 5...240, step: 5) {
                Text(L("Not used for at least \(q.config.idleMin) minutes", "Mindestens \(q.config.idleMin) Minuten nicht benutzt"))
            }
            .onChange(of: q.config.idleMin) { _, _ in q.save() }
            Toggle(L("Also stop their background helpers", "Auch ihre Hintergrund-Helfer beenden"), isOn: $q.config.helpers)
                .onChange(of: q.config.helpers) { _, _ in q.save() }
                .help(L("Windowless helper processes inside the app's bundle, after the app quit. Never login items, system services or launchd jobs.",
                        "Fensterlose Helfer im Bundle der App, nachdem sie beendet ist. Nie Anmeldeobjekte, Systemdienste oder launchd-Jobs."))
            ForEach(q.apps.filter { QuitApps.allowed($0.id) }) { a in
                Toggle(isOn: Binding(get: { q.config.apps.contains(a.id) }, set: { on in
                    if on { if !q.config.apps.contains(a.id) { q.config.apps.append(a.id) } } else { q.config.apps.removeAll { $0 == a.id } }
                    q.save()
                })) {
                    Text("\(Demo.mask(a.name)) – \(PerfText.gb(a.mb))").font(.callout)
                }
            }
            Text(L("Not in this list on purpose: Claude, terminals, Xcode, Finder, calls and meetings, VPNs, password managers, sync and backup tools, and Deploy Center itself.",
                   "Mit Absicht nicht in dieser Liste: Claude, Terminals, Xcode, Finder, Anruf- und Meeting-Apps, VPNs, Passwortmanager, Sync- und Backup-Werkzeuge und Deploy Center selbst."))
                .font(.caption).foregroundStyle(.secondary)
            let notRunning = q.config.apps.filter { id in !q.apps.contains { $0.id == id } }
            if !notRunning.isEmpty {
                Text(L("Picked, not running:", "Ausgewählt, läuft nicht:")).font(.caption).foregroundStyle(.secondary)
                ForEach(notRunning, id: \.self) { id in
                    let name = Demo.mask(QuitApps.appName(id))
                    HStack {
                        Text(name).font(.callout)
                        Spacer()
                        Button { q.config.apps.removeAll { $0 == id }; q.save() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).help(L("Remove from the list", "Aus der Liste entfernen"))
                            .accessibilityLabel(L("Remove \(name)", "\(name) entfernen"))
                    }
                }
            }
            let s = q.suggestion
            if !s.isEmpty {
                HStack {
                    Text(L("Not needed? ", "Nicht benötigt? ") + s.prefix(6).map { "\(Demo.mask($0.name)) (\(PerfText.gb($0.mb)))" }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    // Only the apps named beside the button: nothing unseen goes on the quit list.
                    Button(L("Pick these", "Diese übernehmen")) { q.config.apps.append(contentsOf: s.prefix(6).map(\.id)); q.save() }.controlSize(.small)
                }
            }
            Text(L("Never: Claude, terminals, Xcode, the Simulator, Finder, Deploy Center. Needs Deploy Center running. deploys perf clean shows what would be quit.",
                   "Nie: Claude, Terminals, Xcode, Simulator, Finder, Deploy Center. Deploy Center muss laufen. deploys perf clean zeigt, was beendet würde."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
