// Deploy Center — keeps this Mac awake and unlocked: for good, for a while, until a time,
// while an app runs, while a download grows or while Claude sessions work. A low battery or heat under
// a closed lid ends any of them.

import SwiftUI
import AppKit
import IOKit.pwr_mgt
import ServiceManagement

/// Power assertions (no idle sleep, no display sleep) and a "somebody is here" every 30 seconds,
/// so neither the screen saver nor the lock that follows a dark screen starts. A lock by hand
/// (⌃⌘Q) stays a lock. Closing the lid is beyond any app: that needs `pmset disablesleep`, which
/// macOS only lets an administrator set.
@MainActor final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()

    /// What a session waits for before it ends by itself.
    enum Until: Equatable {
        case forever
        case date(Date)
        case app(bundleID: String, name: String)
        case download(path: String)
        case sessions
    }

    private enum K {
        static let on = "keepAwake", until = "keepAwakeUntil", app = "keepAwakeApp", appName = "keepAwakeAppName"
        static let file = "keepAwakeFile", displayOff = "keepAwakeAllowDisplayOff", saver = "keepAwakeScreenSaverMinutes"
        static let askedLogin = "keepAwakeAskedForLogin", since = "keepAwakeSince", sessions = "keepAwakeSessions"
        /// The app itself turned sleep off for the closed lid (pmset -a disablesleep 1): only then does it turn it back on.
        static let lidByApp = "keepAwakeLidSetByApp"
    }
    private let d = UserDefaults.standard

    @Published private(set) var on: Bool
    @Published private(set) var until: Until
    /// Display off allowed: only the Mac stays awake (downloads, sessions), the screen may go dark and lock.
    @Published var allowDisplayOff: Bool { didSet { d.set(allowDisplayOff, forKey: K.displayOff); apply() } }
    /// 0: never. Otherwise the screen saver may start after this many idle minutes.
    @Published var screenSaverMinutes: Int { didSet { d.set(screenSaverMinutes, forKey: K.saver) } }
    /// What `pmset` says, not what was last clicked: the setting outlives the app.
    @Published private(set) var lidSleepOff = false
    @Published private(set) var error: String?
    /// Redrawn every tick, for the time left.
    @Published private(set) var now = Date()

    private var held: [IOPMAssertionID] = []
    private var userActivity = IOPMAssertionID(0)
    private var tick: Timer?
    private var lastSize: (size: UInt64, at: Date)?
    /// The newest size read in the background (nil size: the file is gone); a big .download package is not walked on the main thread.
    private var downloadProbe: (size: UInt64?, at: Date)?
    private var probing = false
    /// "While Claude sessions work": since when none has, and whether that has lasted long enough.
    private var quietSince: Date?
    private var sessionsOver = false

    private init() {
        on = d.bool(forKey: K.on)
        allowDisplayOff = d.bool(forKey: K.displayOff)
        screenSaverMinutes = d.integer(forKey: K.saver)
        let t = d.double(forKey: K.until)
        if t > 0 { until = .date(Date(timeIntervalSince1970: t)) }
        else if let b = d.string(forKey: K.app) { until = .app(bundleID: b, name: d.string(forKey: K.appName) ?? b) }
        else if let f = d.string(forKey: K.file) { until = .download(path: f) }
        else if d.bool(forKey: K.sessions) { until = .sessions }
        else { until = .forever }
    }

    func start() {
        // The lid is read first: a session that ran out meanwhile ends inside apply(), and only a known "sleep is off"
        // is turned back on. With nothing on, sleep still off from a run that did not end cleanly is handled the same.
        // With keeping awake still on (restart of the Mac) no watcher is left for this run: back on now, while somebody
        // is there to see the password window, not later under a closed lid.
        readLid(afterRead: {
            let me = KeepAwake.shared
            guard me.on else { me.endLid(); return }
            me.apply()   // may end the session, and with it the lid, at once
            if me.on, me.lidNeedsRestore { me.endLid() }
        })
    }

    // MARK: Sessions

    func begin(_ u: Until) {
        until = u
        d.removeObject(forKey: K.since)
        d.removeObject(forKey: K.until); d.removeObject(forKey: K.app); d.removeObject(forKey: K.appName); d.removeObject(forKey: K.file)
        d.removeObject(forKey: K.sessions)
        switch u {
        case .forever: d.set(Date().timeIntervalSince1970, forKey: K.since)
        case .date(let t): d.set(t.timeIntervalSince1970, forKey: K.until)
        case .app(let b, let n): d.set(b, forKey: K.app); d.set(n, forKey: K.appName)
        case .download(let p): d.set(p, forKey: K.file); lastSize = nil; downloadProbe = nil
        case .sessions: d.set(true, forKey: K.sessions); quietSince = nil; sessionsOver = false
        }
        on = true
        d.set(true, forKey: K.on)
        try? FileManager.default.removeItem(at: Self.offNote)   // an older "off" does not end this one
        apply()
    }
    func begin(minutes: Int) { begin(.date(Date().addingTimeInterval(TimeInterval(minutes * 60)))) }

    func end() {
        on = false
        d.set(false, forKey: K.on)
        apply()
        endLid()
    }

    func setOn(_ v: Bool) { v ? begin(.forever) : end() }

    /// Only a timed session can be extended: one that follows an app or a download, or runs without end, stays what it is.
    var canExtend: Bool { if on, case .date = until { return true } else { return false } }

    /// Adds time to a timed session; for any other kind it does nothing.
    func extend(minutes: Int) {
        guard case .date(let t) = until else { return }
        begin(.date(max(t, Date()).addingTimeInterval(TimeInterval(minutes * 60))))
    }

    /// "2 h 0 min", "5 min": rounded up to whole minutes first, then split, so 1:59:59 is not "1 h 0 min".
    nonisolated static func span(secondsLeft left: Int) -> String {
        let minutes = (max(0, left) + 59) / 60
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(max(1, minutes)) min"
    }

    /// "Unlimited", "1 h 20 min left (until 15:30)", "while Safari runs".
    var statusLine: String {
        guard on else { return L("Off", "Aus") }
        switch until {
        case .forever:
            let t = d.double(forKey: K.since)
            guard t > 0 else { return L("Unlimited", "Unbegrenzt") }
            let since = Date(timeIntervalSince1970: t)
            let at = uiDate(since, date: Calendar.current.isDateInToday(since) ? .omitted : .abbreviated, time: .shortened)
            return L("Unlimited (on since \(at))", "Unbegrenzt (an seit \(at))")
        case .date(let t):
            let left = max(0, Int(t.timeIntervalSince(now)))
            // Whole minutes, rounded up: `now` moves every 30 s, so a seconds countdown would jump.
            let span = Self.span(secondsLeft: left)
            let at = uiDate(t, date: Calendar.current.isDateInToday(t) ? .omitted : .abbreviated, time: .shortened)
            return L("\(span) left (until \(at))", "noch \(span) (bis \(at))")
        case .app(_, let n): return L("While \(n) runs", "Solange \(n) läuft")
        case .download(let p):
            let n = (p as NSString).lastPathComponent
            return L("While \(n) downloads", "Solange \(n) lädt")
        case .sessions: return L("While Claude sessions work", "Solange Claude-Sessions arbeiten")
        }
    }

    // MARK: Holding

    private func apply() {
        held.forEach { IOPMAssertionRelease($0) }
        held = []
        tick?.invalidate()
        tick = nil
        error = nil
        guard on else { return }
        var types = [kIOPMAssertionTypePreventUserIdleSystemSleep]
        if !allowDisplayOff { types.append(kIOPMAssertionTypePreventUserIdleDisplaySleep) }
        for type in types {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Deploy Center keeps this Mac awake" as CFString, &id)
            if result == kIOReturnSuccess { held.append(id) }
            else { error = L("macOS refused to keep the Mac awake.", "macOS hat das Wachhalten abgelehnt.") }
        }
        step()
        guard on else { return }   // ended at once: time up, battery low
        tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in KeepAwake.shared.step() }
        }
        // Once only: after that the switch "Open at login" is the user's.
        if !d.bool(forKey: K.askedLogin) {
            d.set(true, forKey: K.askedLogin)
            if SMAppService.mainApp.status == .notRegistered {
                do { try SMAppService.mainApp.register() }
                catch { self.error = L("\"Open at login\" could not be switched on: ", "\"Beim Anmelden öffnen\" ließ sich nicht einschalten: ") + error.localizedDescription }
            }
        }
    }

    /// Written by `deploys mac awake off` (lib/x-mac.sh), also from the iPhone.
    static var offNote: URL { QuitApps.configDir.appendingPathComponent("mac-awake-off") }

    private func step() {
        now = Date()
        guard on else { return }
        if FileManager.default.fileExists(atPath: Self.offNote.path) {
            try? FileManager.default.removeItem(at: Self.offNote)
            end(); return
        }
        if finished() { tellEnded(); end(); return }
        if let strain = Self.strain(onBattery: PollPace.onBattery, percent: Self.batteryPercent,
                                    thermal: ProcessInfo.processInfo.thermalState, lidClosed: Self.lidClosed) {
            tellEnded(strain); end(); return
        }
        guard !allowDisplayOff else { return }
        // A locked screen is left to go dark.
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true else { return }
        // The screen saver may come after that many idle minutes: then no more "somebody is here".
        if screenSaverMinutes > 0 {
            if let any = CGEventType(rawValue: ~0),
               CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any) >= Double(screenSaverMinutes * 60) { return }
        }
        IOPMAssertionDeclareUserActivity("Deploy Center keeps this Mac awake" as CFString, kIOPMUserActiveLocal, &userActivity)
    }

    /// A file's size; for a download package (a folder such as .crdownload or .download) that of everything in it.
    nonisolated static func downloadSize(_ path: String) -> UInt64? {
        let fm = FileManager.default
        var dir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &dir) else { return nil }
        if !dir.boolValue { return (try? fm.attributesOfItem(atPath: path))?[.size] as? UInt64 }
        var sum: UInt64 = 0
        for case let f as String in fm.enumerator(atPath: path) ?? FileManager.DirectoryEnumerator() {
            sum += (try? fm.attributesOfItem(atPath: path + "/" + f))?[.size] as? UInt64 ?? 0
        }
        return sum
    }

    /// A session that ended by itself (time, app, download, sessions at rest, battery, heat) says so: the Mac may
    /// fall asleep from now on. Not for a switch turned off by hand.
    private func tellEnded(_ strain: Strain? = nil) {
        let why: String
        switch (strain, until) {
        case (.battery?, _): why = L("The battery is below 20 %.", "Der Akku ist unter 20 %.")
        case (.heat?, _): why = L("The Mac got too hot with the lid closed.", "Der Mac wurde zugeklappt zu heiß.")
        case (nil, .forever): return
        case (nil, .date): why = L("The time is up.", "Die Zeit ist um.")
        case (nil, .app(_, let name)): why = L("\(name) was closed.", "\(name) wurde beendet.")
        case (nil, .download): why = L("The download is finished.", "Der Download ist fertig.")
        case (nil, .sessions): why = L("No Claude session has worked for 5 minutes.", "Seit 5 Minuten arbeitet keine Claude-Session mehr.")
        }
        Notify.remind(L("Keeping the Mac awake ended", "Wachhalten beendet"), why + " " + L("It may sleep now.", "Der Mac darf jetzt schlafen."), id: "keep-awake-ended")
    }

    private func probeDownload(_ path: String) {
        guard !probing else { return }
        probing = true
        Task.detached(priority: .utility) {
            let n = Self.downloadSize(path)
            await MainActor.run { KeepAwake.shared.downloadProbe = (n, Date()); KeepAwake.shared.probing = false }
        }
    }

    private func probeSessions() {
        guard !probing else { return }
        probing = true
        Task {
            let working = await SessionsHub.shared.working()
            let q = Self.quiet(since: quietSince, working: working, now: Date())
            quietSince = q.since
            sessionsOver = q.over
            probing = false
        }
    }

    private func finished() -> Bool {
        switch until {
        case .forever: return false
        case .date(let t): return t <= Date()
        case .app(let b, _): return NSRunningApplication.runningApplications(withBundleIdentifier: b).isEmpty
        case .download(let p):
            // Over when the file is gone or has not grown for two minutes.
            probeDownload(p)
            // The first answer is not back yet: it counts at the next tick (30 s).
            guard let probe = downloadProbe else { return false }
            guard let size = probe.size else { return true }
            if let last = lastSize, last.size == size { return Date().timeIntervalSince(last.at) > 120 }
            lastSize = (size, Date())
            return false
        case .sessions:
            // Like the download: the answer read in the background counts at the next tick.
            probeSessions()
            return sessionsOver
        }
    }

    // MARK: Lid closed

    private func readLid(afterRead: (@MainActor @Sendable () -> Void)? = nil) {
        Task.detached {
            let off = Self.lidOff(pmset: Self.run("/usr/bin/pmset", ["-g"]).out)
            await MainActor.run {
                KeepAwake.shared.lidSleepOff = off
                // Turned back on outside the app (pmset by hand): nothing of ours to undo any more.
                if !off { KeepAwake.shared.d.removeObject(forKey: K.lidByApp) }
                afterRead?()
            }
        }
    }

    /// "SleepDisabled 1" in `pmset -g`.
    nonisolated static func lidOff(pmset out: String) -> Bool {
        out.split(separator: "\n").contains { $0.split(whereSeparator: \.isWhitespace) == ["SleepDisabled", "1"] }
    }

    /// What happens to sleep with the lid closed when keeping awake ends or the app quits.
    enum LidEnd: Equatable {
        /// Sleep is on: nothing to do.
        case none
        /// The app turned it off: turn it back on.
        case restore
        /// Turned off outside the app (pmset by hand, another tool): left alone, but said clearly.
        case warn
    }
    nonisolated static func lidEnd(lidOff: Bool, setByApp: Bool) -> LidEnd {
        guard lidOff else { return .none }
        return setByApp ? .restore : .warn
    }

    /// Sleep with the lid closed is off and the app did it: quitting asks to turn it back on first.
    var lidNeedsRestore: Bool { Self.lidEnd(lidOff: lidSleepOff, setByApp: d.bool(forKey: K.lidByApp)) == .restore }

    /// Turning sleep off asks for the password (macOS shows its own window; the app never sees it) and starts the root
    /// watcher in the same call. Turning it back on is left to that watcher, which needs no window: a closed lid hides it.
    /// The password is asked again only when no watcher did it (sleep turned off elsewhere or by an older version).
    func setLidSleepOff(_ off: Bool, done: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let flag = Self.lidFlag
        let script = Self.lidScript(off: off, flag: flag, pid: ProcessInfo.processInfo.processIdentifier)
        let setByApp = d.bool(forKey: K.lidByApp)
        Task.detached {
            let fm = FileManager.default
            var ok = false, failure = ""
            if off {
                try? fm.createDirectory(atPath: (flag as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                fm.createFile(atPath: flag, contents: nil)
            } else {
                try? fm.removeItem(atPath: flag)
                // The watcher looks every 2 seconds.
                for _ in 0..<(setByApp ? 6 : 0) where !ok {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    let g = Self.run("/usr/bin/pmset", ["-g"])
                    ok = g.ok && !Self.lidOff(pmset: g.out)
                }
            }
            if !ok {
                let r = Self.run("/usr/bin/osascript", ["-e", script])
                ok = r.ok
                // -128: the password window was closed, which is not an error.
                if !r.ok, !r.err.contains("-128") { failure = r.err }
            }
            let result = (ok: ok, failure: failure)
            await MainActor.run {
                let me = KeepAwake.shared
                me.error = result.failure.isEmpty ? nil : result.failure
                if result.ok {
                    if off { me.d.set(true, forKey: K.lidByApp) } else { me.d.removeObject(forKey: K.lidByApp) }
                    me.lidSleepOff = off
                }
                me.readLid()
                done?(result.ok)
            }
        }
    }

    /// Keeping awake ended (time, app, download or by hand): sleep with the lid closed goes back on if the app turned
    /// it off. Turned off elsewhere, or the password window closed: a clear warning, the Mac would not sleep in a bag.
    private func endLid() {
        switch Self.lidEnd(lidOff: lidSleepOff, setByApp: d.bool(forKey: K.lidByApp)) {
        case .none: return
        case .warn: warnLid(setElsewhere: true)
        case .restore: setLidSleepOff(false) { ok in if !ok { KeepAwake.shared.warnLid(setElsewhere: false) } }
        }
    }

    /// Before the app quits: back on, then `done` (also when it could not be turned back on, after a warning).
    func restoreLidBeforeQuit(_ done: @escaping @MainActor @Sendable () -> Void) {
        setLidSleepOff(false) { ok in
            if !ok { KeepAwake.shared.warnLid(setElsewhere: false) }
            done()
        }
    }

    private func warnLid(setElsewhere: Bool) {
        let why = setElsewhere
            ? L("It was turned off outside Deploy Center, so the app leaves it alone.", "Er wurde außerhalb von Deploy Center abgeschaltet, deshalb lässt die App ihn so.")
            : L("It could not be turned back on.", "Er ließ sich nicht wieder einschalten.")
        let text = L("Sleep is still off for the whole Mac, even with the lid closed. ", "Der Ruhezustand ist für den ganzen Mac weiter aus, auch zugeklappt. ")
            + why + " " + L("A closed MacBook gets warm: switch off “Stay awake with the lid closed” or run sudo pmset -a disablesleep 0.",
                            "Ein zugeklapptes MacBook wird warm: „Auch zugeklappt wach bleiben“ ausschalten oder sudo pmset -a disablesleep 0 ausführen.")
        error = text
        Notify.remind(L("Mac still won't sleep", "Mac schläft weiterhin nicht"), text, id: "keep-awake-lid")
    }

    /// Picks the file whose download keeps the Mac awake.
    func pickDownload() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.message = L("The Mac stays awake until this file stops growing for two minutes.",
                          "Der Mac bleibt wach, bis diese Datei zwei Minuten nicht mehr wächst.")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let u = panel.url { begin(.download(path: u.path)) }
    }

    private nonisolated static func run(_ path: String, _ args: [String]) -> (ok: Bool, out: String, err: String) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return (false, "", error.localizedDescription) }
        // Both pipes at once: a full stderr pipe would stop the process while only stdout is read.
        nonisolated(unsafe) var e = Data()
        let errRead = DispatchGroup()
        DispatchQueue.global().async(group: errRead) { e = err.fileHandleForReading.readDataToEndOfFile() }
        let o = out.fileHandleForReading.readDataToEndOfFile()
        errRead.wait()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }
}

/// The switches in Settings → General.
struct KeepAwakeToggles: View {
    @ObservedObject private var awake = KeepAwake.shared

    var body: some View {
        Toggle(L("Keep this Mac awake and unlocked", "Mac wach und entsperrt halten"),
               isOn: Binding(get: { awake.on }, set: { awake.setOn($0) }))
            .help(L("No sleep, no screen saver, no automatic lock while Deploy Center runs. Anyone at this Mac can use it. Also turns on “Open at login” once. Timed sessions are in the menu bar. Ends below 20 % battery, or when the Mac gets too hot with the lid closed.",
                    "Kein Ruhezustand, kein Bildschirmschoner, keine automatische Sperre, solange Deploy Center läuft. Jeder am Mac kann ihn benutzen. Schaltet einmalig „Beim Anmelden öffnen“ ein. Zeitlich begrenzte Sitzungen gibt es in der Menüleiste. Endet unter 20 % Akku oder wenn der Mac zugeklappt zu heiß wird."))
        if awake.on {
            Text(awake.statusLine).font(.caption).foregroundStyle(.secondary)
        }
        Toggle(L("Allow the display to turn off", "Ausschalten des Displays erlauben"), isOn: $awake.allowDisplayOff)
        Picker(L("Allow the screen saver after", "Bildschirmschoner erlauben nach"), selection: $awake.screenSaverMinutes) {
            Text(L("Never", "Nie")).tag(0)
            ForEach([5, 10, 15, 30, 45, 60], id: \.self) { Text(L("\($0) min idle", "\($0) Min. Inaktivität")).tag($0) }
        }
        Toggle(L("Stay awake with the lid closed (asks for your password)", "Auch zugeklappt wach bleiben (fragt nach dem Passwort)"),
               isOn: Binding(get: { awake.lidSleepOff }, set: { awake.setLidSleepOff($0) }))
            .help(L("Turns sleep off for the whole Mac. It goes back on by itself when keeping awake ends or the app quits. A closed MacBook gets warm: not in a bag.",
                    "Schaltet den Ruhezustand des ganzen Macs ab. Er geht von selbst wieder an, wenn das Wachhalten endet oder die App beendet wird. Ein zugeklapptes MacBook wird warm: nicht in die Tasche."))
        if let error = awake.error { Text(error).font(.caption).foregroundStyle(Color.dangerText) }
    }
}

/// The "Keep awake" submenu of the menu bar icon: what Amphetamine offers, inside Deploy Center.
struct KeepAwakeMenu: View {
    @ObservedObject private var awake = KeepAwake.shared

    var body: some View {
        Menu((awake.on ? "☀︎ " : "") + L("Keep awake", "Wach halten") + " – " + awake.statusLine) { KeepAwakeMenuItems() }
    }
}

/// In the main window's top bar, next to "Mac: …": whether the Mac is kept awake, and the same menu.
struct KeepAwakePill: View {
    @ObservedObject private var awake = KeepAwake.shared
    @State private var open = false

    var body: some View {
        if HeaderRules.awakePillVisible(on: awake.on) { pill }
        else {
            // Off is the usual state: only a small moon stays, so keeping the Mac awake is still one click away.
            Button { open.toggle() } label: { Image(systemName: "moon.zzz").foregroundStyle(.secondary).hitArea() }
                .buttonStyle(.borderless)
                .popover(isPresented: $open, arrowEdge: .bottom) { popoverBody }
                .help(L("Keep this Mac awake …", "Diesen Mac wach halten …"))
                .accessibilityLabel(L("Keep awake: ", "Wach halten: ") + awake.statusLine)
                .padding(.trailing, 8)
        }
    }

    private var popoverBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            KeepAwakeToggles()
            Menu(L("Start a session", "Sitzung starten")) { KeepAwakeMenuItems() }.fixedSize()
            Divider()
            AwakeHoldersView()
        }
        .padding(14).frame(width: 380)
    }

    private var pill: some View {
        // A plain button with a capsule, like the disk pill: a borderless Menu here rendered with no width.
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: awake.on ? "sun.max.fill" : "moon.zzz").foregroundStyle(awake.on ? Color.yellow : Color.secondary)
                Text(L("Awake: ", "Wach: ") + awake.statusLine).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(awake.on ? Color.yellow.opacity(0.18) : Color.secondary.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize().font(.callout)
        .popover(isPresented: $open, arrowEdge: .bottom) { popoverBody }
        .help(awake.on ? L("Deploy Center keeps this Mac awake and unlocked.", "Deploy Center hält diesen Mac wach und entsperrt.")
                       : L("Sleep and the automatic lock are as macOS sets them.", "Ruhezustand und automatische Sperre wie in macOS eingestellt."))
        .accessibilityLabel(L("Keep awake: ", "Wach halten: ") + awake.statusLine)
        .padding(.trailing, 8)
    }
}

/// The items of both menus.
struct KeepAwakeMenuItems: View {
    @ObservedObject private var awake = KeepAwake.shared

    var body: some View {
            if awake.on {
                Text(awake.statusLine)
                if awake.canExtend {
                    Menu(L("Extend by", "Verlängern um")) {
                        ForEach([15, 30, 60, 120], id: \.self) { m in
                            Button(m < 60 ? L("\(m) minutes", "\(m) Minuten") : L("\(m / 60) h", "\(m / 60) Std.")) { awake.extend(minutes: m) }
                        }
                    }
                }
                Button(L("End session", "Sitzung beenden")) { awake.end() }
                Divider()
            }
            Section(L("Start a new session", "Neue Sitzung starten")) {
                Button(L("Unlimited", "Unbegrenzt")) { awake.begin(.forever) }
                Button(L("While Claude sessions work", "Solange Claude-Sessions arbeiten")) { awake.begin(.sessions) }
                Menu(L("Minutes", "Minuten")) {
                    ForEach([5, 10, 15, 30, 45], id: \.self) { m in Button(L("\(m) minutes", "\(m) Minuten")) { awake.begin(minutes: m) } }
                }
                Menu(L("Hours", "Stunden")) {
                    ForEach([1, 2, 3, 4, 6, 8, 12, 24], id: \.self) { h in Button(L("\(h) h", "\(h) Std.")) { awake.begin(minutes: h * 60) } }
                }
                Menu(L("Until", "Bis")) {
                    ForEach(Self.fullHours(), id: \.self) { t in
                        Button(uiDate(t, date: Calendar.current.isDateInToday(t) ? .omitted : .abbreviated, time: .shortened)) { awake.begin(.date(t)) }
                    }
                }
                Menu(L("While an app runs", "Während die App läuft")) {
                    ForEach(Self.runningApps(), id: \.bundleID) { a in
                        Button(a.name) { awake.begin(.app(bundleID: a.bundleID, name: a.name)) }
                    }
                }
                Button(L("While a file downloads …", "Während die Datei runterlädt …")) { awake.pickDownload() }
            }
            Divider()
            Toggle(L("Allow the display to turn off", "Ausschalten des Displays erlauben"), isOn: $awake.allowDisplayOff)
            Toggle(L("Stay awake with the lid closed", "Auch zugeklappt wach bleiben"),
                   isOn: Binding(get: { awake.lidSleepOff }, set: { awake.setLidSleepOff($0) }))
            Picker(L("Screen saver after", "Bildschirmschoner nach"), selection: $awake.screenSaverMinutes) {
                Text(L("Never", "Nie")).tag(0)
                ForEach([5, 10, 15, 30, 45, 60], id: \.self) { Text(L("\($0) min idle", "\($0) Min. Inaktivität")).tag($0) }
            }
    }
}

extension KeepAwakeMenuItems {
    /// The next twelve full hours.
    static func fullHours() -> [Date] {
        let cal = Calendar.current
        guard let next = cal.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return [] }
        return (0..<12).compactMap { cal.date(byAdding: .hour, value: $0, to: next) }
    }

    struct RunningApp { let bundleID: String; let name: String }
    static func runningApps() -> [RunningApp] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { a in
                guard let b = a.bundleIdentifier, seen.insert(b).inserted else { return nil }
                return RunningApp(bundleID: b, name: a.localizedName ?? b)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
