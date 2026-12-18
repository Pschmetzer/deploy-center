// Deploy Center for iPhone — The state: projects from Vercel, Render and GitHub, deploys and rollbacks.
// Everything goes from this phone straight to the person's own accounts. There is no server of ours.

import Foundation
import LocalAuthentication
import Network
import UIKit
import UserNotifications
import WidgetKit

@MainActor
final class PhoneStore: ObservableObject {
    @Published var projects: [PhoneProject] = []
    @Published var loading = false
    @Published var loadedAt: Date?
    @Published var errors: [String] = []
    /// Providers whose newest read failed: their rows are the last ones read successfully.
    @Published var stale: Set<ProviderKind> = []
    @Published var running: [String: String] = [:]      // project key → state of the deploy being followed
    /// The end of the last deploy started here, per project key: stays in the detail after the message has gone.
    @Published var lastOwn: [String: (text: String, ok: Bool, at: Date)] = [:]
    @Published var message: String?
    @Published var messageIsError = false
    /// The project whose deploy waits out the undo window (IDEEN-72 C61); clearing it takes the deploy back.
    @Published var undoKey: String?
    /// Counts every message, so the same text twice in a row is announced and felt twice.
    @Published var messageSerial = 0
    /// A project to show, from a widget link or a notification.
    @Published var openKey: String?
    /// The first followed deploy: the window explains the end-of-deploy note before the system asks.
    @Published var askNotes = false
    /// A note asked to deploy this project: the window opens the confirmation for it.
    @Published var confirmDeployKey: String?
    /// A note asked for the build log of this project.
    @Published var logKey: String?
    /// The iCloud Keychain item was read once (off the main thread); until then "no account" is not sure.
    @Published var booted = false
    @Published var demo: Bool {
        didSet { UserDefaults.standard.set(demo, forKey: "demo"); Task { await reload() } }
    }
    /// "Do not use the Mac's keys on this iPhone": a local choice, the Mac keeps sharing them.
    /// Also set by "Remove all keys from this iPhone", until the person connects again.
    @Published var ignoreLink: Bool {
        didSet { UserDefaults.standard.set(ignoreLink, forKey: "ignoreLink"); Task { await reload() } }
    }
    /// Set from the switch "Unlock on open": the list stays covered until Face ID passes.
    @Published var locked = false
    /// No network path: loads are skipped instead of waiting for three time-outs.
    @Published var offline = false
    /// A key was refused (401/403) in the last load: the list offers the settings.
    @Published var keyRefused = false

    enum TokenKey: String, CaseIterable {
        case vercel, vercelTeam, render, github
        /// The same key in what the Mac hands over.
        var linked: WritableKeyPath<LinkedKeys, String> {
            switch self {
            case .vercel: \.vercel
            case .vercelTeam: \.vercelTeam
            case .render: \.render
            case .github: \.github
            }
        }
    }

    private var deployIds: [String: String] = [:]       // project key → id of the deploy being followed

    /// One store for the app and the background refresh, so what the background read shows up on return.
    static let shared = PhoneStore()
    private let path = NWPathMonitor()

    private init() {
        #if DEBUG
        let argDemo = ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        let argDemo = false
        #endif
        let d = UserDefaults.standard
        demo = argDemo || d.bool(forKey: "demo")
        // "ignoreMacLink" was the key of the switch before it and "Remove all keys" became one setting.
        ignoreLink = d.bool(forKey: "ignoreLink") || d.bool(forKey: "ignoreMacLink")
        locked = Self.lockOnOpen && !demo
        // The last state at once, then the network: the list is never empty only because it is loading.
        if !demo, let last = Background.loadLast() { projects = Self.sorted(last.projects); loadedAt = last.at }
        path.pathUpdateHandler = { p in
            let off = p.status != .satisfied
            Task { @MainActor in
                let store = PhoneStore.shared
                guard store.offline != off else { return }
                store.offline = off
                // Back online after a skipped load: read again.
                if !off && store.hasAccount && !store.demo { await store.reload() }
            }
        }
        path.start(queue: DispatchQueue(label: "app.deploycenter.ios.path"))
    }

    /// The keys the Mac app handed over through iCloud Keychain (shared/PhoneLink.swift), if any.
    @Published var linked: LinkedKeys?
    /// What the Mac's autopilot did last (speed mode, backlog, disk, Claude limit); nil without the iPhone link.
    @Published var autopilot: PhoneLink.AutopilotState?

    var hasAccount: Bool { token(.vercel) != nil || token(.render) != nil }
    /// A key typed (or scanned) on this phone wins; otherwise the one from the Mac.
    func token(_ k: TokenKey) -> String? { ownToken(k) ?? linkedToken(k) }
    /// The Vercel team goes with the token it belongs to: a token typed here never goes out with the Mac's team.
    func vercelTeamToken() -> String? { ownToken(.vercel) != nil ? ownToken(.vercelTeam) : linkedToken(.vercelTeam) }

    /// The keychain is read once per key, not on every redraw. A failed read (the device still locked
    /// after a restart) is not kept, so it does not count as "no key" until the app quits.
    private var ownCache: [TokenKey: String?] = [:]
    /// A failed read is only remembered for two seconds: the view body asks on every redraw, and each ask
    /// would hit the keychain on the main thread again.
    private var failedReadAt: [TokenKey: Date] = [:]
    func ownToken(_ k: TokenKey) -> String? {
        if let kept = ownCache[k] { return kept }
        if let at = failedReadAt[k], Date().timeIntervalSince(at) < 2 { return nil }
        switch Keychain.lookup(k.rawValue) {
        case .found(let v): let t = v.isEmpty ? nil : v; ownCache[k] = .some(t); failedReadAt[k] = nil; return t
        case .missing: ownCache[k] = .some(nil); failedReadAt[k] = nil; return nil
        case .failed: failedReadAt[k] = Date(); return nil
        }
    }
    /// Every write goes through here, so the kept copy never differs from the keychain.
    @discardableResult
    func setOwnToken(_ k: TokenKey, _ value: String) -> Bool {
        let ok = Keychain.set(k.rawValue, value)
        // A limit belongs to the token that hit it: a new GitHub token is tried at once.
        if k == .github { RateGate.clear() }
        ownCache[k] = nil; failedReadAt[k] = nil
        return ok
    }
    /// The keychain may have changed while the app was away (or was locked): read it again.
    func forgetKeptTokens() { ownCache = [:]; failedReadAt = [:] }
    func linkedToken(_ k: TokenKey) -> String? {
        guard let l = linked, !ignoreLink else { return nil }
        let v: String
        switch k { case .vercel: v = l.vercel; case .vercelTeam: v = l.vercelTeam; case .render: v = l.render; case .github: v = l.github }
        return v.isEmpty ? nil : v
    }
    /// iCloud Keychain can take a minute after the Mac wrote: read again when the app comes back.
    /// Synced items can be slow to read, so never on the main thread.
    func refreshLink() async {
        let l = await Task.detached { PhoneLink.read() }.value
        if l != linked { linked = l }
        let a = l == nil ? nil : await Task.detached { PhoneLink.readAutopilot() }.value
        if a != autopilot { autopilot = a }
        booted = true
    }
    /// "Check again" in the connect sheet: the person wants the Mac link back.
    func useLinkAgain() { if ignoreLink { ignoreLink = false }; Task { await refreshLink() } }
    var linkAvailable: Bool { PhoneLink.group != nil }

    /// Keys from the Mac's QR code: kept on this phone only, like typed ones. Empty fields keep what
    /// is already here (a code without a GitHub token does not remove the one typed on the phone);
    /// the Vercel team goes with the Vercel token.
    @discardableResult
    func adopt(_ k: LinkedKeys) -> Bool {
        func given(_ v: String) -> Bool { !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var ok = true
        if given(k.vercel) {
            ok = setOwnToken(.vercel, k.vercel) && ok
            ok = setOwnToken(.vercelTeam, k.vercelTeam) && ok
            teamCache = nil
        }
        if given(k.render) { ok = setOwnToken(.render, k.render) && ok }
        if given(k.github) { ok = setOwnToken(.github, k.github) && ok }
        if !ok { say(L("Could not save every key in this device's keychain. Try again.",
                       "Konnte nicht jeden Schlüssel im Schlüsselbund dieses Geräts sichern. Versuch es noch einmal."), error: true) }
        if demo { demo = false } else { Task { await reload() } }
        return ok
    }

    /// Removes every key typed or scanned on this phone. The Mac's iCloud item stays (it is the Mac's).
    func forgetOwnKeys() {
        for k in TokenKey.allCases { setOwnToken(k, "") }
        // Without the Mac's keys too nothing is left to show: clear what the keys' data left behind, as "Remove all keys" does.
        if linkedToken(.vercel) == nil && linkedToken(.render) == nil { wipeTraces() }
        else { teamCache = nil; ETags.shared.removeAll(); HistoryCache.clear(); RenderDeps.shared.removeAll(); LogCache.clear() }
        Task { await reload() }
    }

    // MARK: App lock (optional)

    static var lockOnOpen: Bool { UserDefaults.standard.bool(forKey: "lockOnOpen") }
    /// Names stay off the lock screen, Siri, Spotlight and Live Activities: behind the app lock, or hidden altogether.
    static var hideNames: Bool { lockOnOpen || NameMask.on }

    /// Face ID, Touch ID or the code. A device without any code cannot lock: it stays open.
    func unlock() async {
        guard locked, !unlocking else { return }
        unlocking = true
        defer { unlocking = false }
        // "Face ID or Touch ID only" (Settings) also holds for the lock: no code on the way in. Only a locked-out
        // biometry (iOS asks for the device code to reset it anyway) or one that is not set up falls back to the code.
        var policy: LAPolicy = .deviceOwnerAuthentication
        if UserDefaults.standard.bool(forKey: "biometricsOnly"), LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) {
            policy = .deviceOwnerAuthenticationWithBiometrics
        }
        let reason = L("Unlock Deploy Center", "Deploy Center entsperren")
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(policy, error: nil) else { locked = false; return }
        do {
            if try await ctx.evaluatePolicy(policy, localizedReason: reason) { locked = false }
        } catch let e as LAError where e.code == .biometryLockout && policy == .deviceOwnerAuthenticationWithBiometrics {
            if (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true { locked = false }
        } catch {}
    }
    private var unlocking = false
    /// Only on going to the background: the Face ID sheet itself makes the app inactive.
    func lockIfWanted() {
        guard Self.lockOnOpen, !demo, !locked else { return }
        if LockGrace.minutes == 0 { locked = true } else if awaySince == nil { awaySince = Date() }
    }
    /// Since when the app is in the background with a grace period running.
    private var awaySince: Date?
    /// True once that period is over: the cover stays up until `lockIfAway` has locked.
    var graceExpired: Bool { awaySince.map { LockGrace.expired(since: $0, now: Date(), minutes: LockGrace.minutes) } ?? false }
    /// Back in the foreground: locks when the app was away longer than the grace period.
    func lockIfAway() {
        if graceExpired && Self.lockOnOpen && !demo { locked = true }
        awaySince = nil
    }

    /// "Face ID", "Touch ID", "Optic ID" or the device code, for texts that name it.
    var unlockName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)   // sets biometryType
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return L("the device code", "dem Gerätecode")
        }
    }

    // MARK: Removing everything from this phone

    /// Deletes the keys typed or scanned here, stops using the Mac link on this phone (the Mac and iCloud
    /// keep theirs), and clears what the widget and the notes kept.
    func removeAllKeys() {
        for k in TokenKey.allCases { setOwnToken(k, "") }
        wipeTraces()
        if !ignoreLink { ignoreLink = true }    // reloads: with no key nothing is read
    }

    /// Everything the phone kept from the accounts' data: the list, the widget picture, the names in
    /// quick actions and Spotlight, the badge, delivered notes (they name projects), Live Activities
    /// on the lock screen and the little state that belongs to them.
    private func wipeTraces() {
        teamCache = nil
        ETags.shared.removeAll()
        HistoryCache.clear(); LogCache.clear(); RenderDeps.shared.removeAll(); RateGate.clear()
        projects = []; errors = []; stale = []; loadedAt = nil; keyRefused = false
        try? FileManager.default.removeItem(at: Background.lastURL)
        if let url = DeploySnapshot.groupURL { try? FileManager.default.removeItem(at: url) }
        let d = UserDefaults.standard
        for k in [Background.providerTimesKey, Background.lastRunKey, RateGate.key, FollowedRuns.defaultsKey, "widgetReloadAt", Notes.mutedKey, "usedQRCodes", NoteChoice.mutedKey, Snooze.defaultsKey, Pins.defaultsKey, ProjectNotes.defaultsKey, SinceVisit.defaultsKey, QueueAlarm.notedKey, RefreshPlan.changedKey, FocusNotes.key, NoteInbox.defaultsKey, StaleWaiting.notedKey, CauseMemo.key, FailureReminder.notedKey] { d.removeObject(forKey: k) }
        WidgetCenter.shared.reloadAllTimelines()
        QuickActions.update([]); Spotlight.index([], demo: demo)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        LiveDeploy.endAll()
        MorningSummaryNote.cancel(); EveningSummaryNote.cancel()
        Task { await updateBadge() }
    }

    var waiting: [PhoneProject] { projects.filter { $0.group == .waiting } }
    var waitingPRs: Int { projects.waitingPRCount }

    /// The project a note is about: a tap on the note opens it.
    private(set) var messageProject: String?
    func say(_ text: String, error: Bool = false, project: String? = nil) {
        messageProject = project
        message = text; messageIsError = error; messageSerial += 1    // the toast shows it and VoiceOver hears it there
    }
    func fail(_ text: String) { say(text, error: true) }

    // MARK: Loading

    /// A reload asked for while one runs is not dropped: it runs once more right after.
    private var reloadAgain = false

    /// Returns once a load that started after the call has finished (also when one was already running).
    /// False when it was cut off (the background refresh ran out of time): then nothing was replaced.
    @discardableResult
    func reload(inBackground: Bool = false) async -> Bool {
        // A person waiting for the list (not the background run) wants the foreground timeouts, also when a background
        // run started the load; a background run that joins a foreground load gets its own, shorter pass afterwards.
        // "Strict protection": the keys are for the unlocked, open app only, so nothing is read in the background.
        if inBackground && Keychain.strict { return false }
        if !inBackground { wantsForeground = true }
        if loading {
            reloadAgain = true
            while loading && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            return !Task.isCancelled && lastLoadComplete
        }
        loading = true
        repeat {
            reloadAgain = false
            let background = !wantsForeground
            wantsForeground = false
            lastLoadComplete = await HTTP.$inBackground.withValue(background) { await load() }
        } while reloadAgain && !Task.isCancelled
        loading = false
        await MorningSummaryNote.schedule(projects, demo: demo)
        await EveningSummaryNote.schedule(projects, demo: demo)
        if !inBackground { followForeignBuilds() }
        return lastLoadComplete
    }
    private var lastLoadComplete = false
    private var wantsForeground = false

    /// Pull to refresh: offline there is nothing to read, and the spinner must not just vanish.
    func refreshByHand() async {
        if offline && !demo {
            let when = loadedAt.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)) }
            say(when.map { L("Offline. Showing the state of \($0).", "Offline. Stand von \($0).") } ?? L("Offline.", "Offline."))
            return
        }
        await reload()
    }
    /// Rows of a provider that cannot be read are shown for a day at most.
    static let rowsExpire: TimeInterval = 24 * 3600

    /// The resolved Vercel team, per token: asked once, not on every status poll.
    private var teamCache: (token: String, team: String?, teams: Int)?
    private func vercelTeam(_ v: String) async throws -> (id: String?, teams: Int) {
        if let t = vercelTeamToken() { return (t, 1) }
        if let c = teamCache, c.token == v { return (c.team, c.teams) }
        let r = try await Vercel.resolveTeam(token: v)
        teamCache = (v, r.id, r.teams)
        return r
    }

    /// What one provider answered: its rows and notes, or the error. Read concurrently in `load`.
    private struct ProviderLoad {
        let provider: ProviderKind
        var list: [PhoneProject] = []
        var notes: [String] = []
        var teamNote: String? = nil
        var error: Error? = nil
    }

    private func loadVercel(_ v: String?) async -> ProviderLoad? {
        guard let v else { return nil }
        var out = ProviderLoad(provider: .vercel)
        do {
            teamCache = nil   // a new load may follow a new team; the polls in between reuse it
            let team = try await vercelTeam(v)
            if team.id == nil && team.teams > 1 {
                out.teamNote = L("Vercel: \(team.teams) teams, so only the personal account is shown. Enter a team id in Settings.",
                                 "Vercel: \(team.teams) Teams, darum nur das persönliche Konto. Team-ID in den Einstellungen eintragen.")
            }
            let r = try await Vercel(token: v, team: team.id).projects()
            out.list = r.list; out.notes = r.notes
        } catch { out.error = error }
        return out
    }

    private func loadRender(_ r: String?) async -> ProviderLoad? {
        guard let r else { return nil }
        var out = ProviderLoad(provider: .render)
        do {
            let x = try await Render(key: r).projects()
            out.list = x.list; out.notes = x.notes
        } catch { out.error = error }
        return out
    }

    private func load() async -> Bool {
        await refreshLink()
        if demo {
            projects = DemoData.projects(); loadedAt = Date(); errors = []; stale = []; keyRefused = false
            Background.providerTimes = [:]; writeSnapshot(); return true
        }
        // Offline: keep what is there; the list says so, and the path monitor reloads when it is back.
        if offline { return false }
        let previous = projects.isEmpty ? (Background.readLast() ?? []) : projects
        var all: [PhoneProject] = [], errs: [String] = [], failed: Set<ProviderKind> = [], refused = false
        var configured: Set<String> = [], read: Set<ProviderKind> = []
        func note(_ provider: ProviderKind, _ error: Error) {
            if (error as? APIError)?.isAuth == true { refused = true }
            errs.append(provider.rawValue + ": " + describe(error, provider)); failed.insert(provider)
        }
        // Both providers at once: the wait is the slower one, not the sum.
        async let vercelLoad = loadVercel(token(.vercel))
        async let renderLoad = loadRender(token(.render))
        for l in [await vercelLoad, await renderLoad].compactMap({ $0 }) {
            configured.insert(l.provider.rawValue)
            if let t = l.teamNote { errs.append(t) }
            if let e = l.error { note(l.provider, e); continue }
            read.insert(l.provider)
            all += l.list; errs += l.notes.map { l.provider.rawValue + ": " + $0 }
        }
        // iOS ended the background time: keep what was there, write nothing half-done.
        if Task.isCancelled { return false }
        await fillFromGitHub(&all)
        if Task.isCancelled { return false }
        // A provider that failed keeps its last rows: an outage or a spent limit is not "nothing waits".
        // But not for ever: rows older than a day are dropped, and the time shown is the oldest provider's, not now.
        let now = Date()
        var times = Background.providerTimes.filter { configured.contains($0.key) }
        for k in read { times[k.rawValue] = now }
        for k in failed {
            let kept = previous.filter { $0.provider == k }
            if kept.isEmpty { continue }
            let since = times[k.rawValue] ?? loadedAt ?? now
            if now.timeIntervalSince(since) > Self.rowsExpire {
                let when = since.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale))
                errs.append(k.rawValue + ": " + L("The rows from \(when) are too old and were removed.", "Die Zeilen vom \(when) sind zu alt und wurden entfernt."))
                times[k.rawValue] = nil
            } else {
                all += kept; times[k.rawValue] = since
            }
        }
        Background.providerTimes = times
        projects = Self.sorted(all)
        errors = errs; stale = failed; keyRefused = refused
        loadedAt = times.values.min() ?? now
        writeSnapshot()
        await updateBadge()
        // What the person has seen; the background refresh only notes what is new after this.
        Background.writeLast(projects)
        return true
    }

    /// One GitHub read per repo and branch, then one per other live commit of it (the open PRs are
    /// the repo's, so they are read once). At most four at a time.
    private func fillFromGitHub(_ all: inout [PhoneProject]) async {
        let gh = GitHub(token: token(.github))
        func rb(_ p: PhoneProject) -> String? { guard let r = p.repo, let b = p.branch else { return nil }; return r + "@" + b }
        var first: [String: PhoneProject] = [:]
        for p in all { if let k = rb(p), first[k] == nil { first[k] = p } }
        let filled = await Self.fillAll(gh, first.map { ($0.key, $0.value, nil) })
        var second: [String: (PhoneProject, (Int, Bool)?)] = [:]
        for p in all {
            guard let k = rb(p), let f = filled[k], f.liveSha != p.liveSha else { continue }
            second[k + "@" + (p.liveSha ?? "")] = (p, f.openPRs.map { ($0, f.openPRsCapped) })
        }
        let more = await Self.fillAll(gh, second.map { ($0.key, $0.value.0, $0.value.1) })
        for i in all.indices {
            guard let k = rb(all[i]), let f = filled[k] else { continue }
            if f.liveSha == all[i].liveSha { all[i] = .merging(all[i], f) }
            else if let m = more[k + "@" + (all[i].liveSha ?? "")] { all[i] = .merging(all[i], m) }
        }
    }

    nonisolated private static func fillAll(_ gh: GitHub, _ jobs: [(String, PhoneProject, (Int, Bool)?)]) async -> [String: PhoneProject] {
        var out: [String: PhoneProject] = [:]
        await withTaskGroup(of: (String, PhoneProject).self) { g in
            var n = 0
            for (key, p, prs) in jobs {
                if n >= 4, let (k, v) = await g.next() { out[k] = v; n -= 1 }
                g.addTask { var x = p; await gh.fill(&x, openPRs: prs); return (key, x) }
                n += 1
            }
            for await (k, v) in g { out[k] = v }
        }
        return out
    }

    /// Building and failed first; waiting by PRs, then the longest waiting; the rest by name.
    static func sorted(_ all: [PhoneProject]) -> [PhoneProject] {
        all.sorted { a, b in
            if a.group != b.group { return a.group.rawValue < b.group.rawValue }
            if a.group == .waiting {
                if (a.pendingPRs ?? 0) != (b.pendingPRs ?? 0) { return (a.pendingPRs ?? 0) > (b.pendingPRs ?? 0) }
                let da = a.oldestPendingAt ?? .distantFuture, db = b.oldestPendingAt ?? .distantFuture
                if da != db { return da < db }
            }
            return PhoneProject.nameOrder(a, b)
        }
    }

    /// An error in words; a refused key that came from the Mac says where to fix it.
    func describe(_ error: Error, _ provider: ProviderKind) -> String {
        let key: TokenKey = provider == .vercel ? .vercel : .render
        if let e = error as? APIError, e.status == 401, ownToken(key) == nil, linkedToken(key) != nil {
            return L("The key from the Mac was refused. Connect again in the Mac app (Settings → iPhone).",
                     "Der Schlüssel vom Mac wurde abgelehnt. Verbinde in der Mac-App neu (Einstellungen → iPhone).")
        }
        return explain(error)
    }

    // MARK: Deploy, cancel and rollback (Face ID first)

    /// Before Face ID: with no network the request would wait for one, and could start the build much later.
    private func requireOnline() -> Bool {
        guard offline else { return true }
        fail(L("You are offline. Nothing was started.", "Du bist offline. Es wurde nichts gestartet."))
        return false
    }

    /// True while a Face ID question of a deploy is open: the app is inactive then, but nothing needs covering.
    @Published var authenticating = false

    func authenticate(_ reason: String) async -> Bool {
        authenticating = true
        defer { authenticating = false }
        let ctx = LAContext()
        var err: NSError?
        // Face ID or Touch ID, with the passcode as a fallback; "Biometrics only" in Settings drops the
        // fallback (someone who watched the passcode could otherwise deploy to production).
        var policy: LAPolicy = UserDefaults.standard.bool(forKey: "biometricsOnly") ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        // No Face ID set up (or locked out): "biometrics only" cannot be met, so the passcode stays the way in
        // instead of a message about a passcode that exists.
        if policy == .deviceOwnerAuthenticationWithBiometrics, !ctx.canEvaluatePolicy(policy, error: nil) { policy = .deviceOwnerAuthentication }
        guard ctx.canEvaluatePolicy(policy, error: &err) else {
            fail(L("Set a passcode on this device to deploy from it.", "Lege einen Code für dieses Gerät fest, um von hier zu deployen."))
            return false
        }
        do { return try await ctx.evaluatePolicy(policy, localizedReason: reason) }
        catch let e as LAError {
            switch e.code {
            case .userCancel, .systemCancel, .appCancel, .userFallback:
                say(L("Canceled. Nothing was started.", "Abgebrochen. Es wurde nichts gestartet."))
            case .biometryLockout:
                say(L("Face ID is locked after too many tries. Unlock the device with its code, then try again.",
                      "Face ID ist nach zu vielen Versuchen gesperrt. Entsperre das Gerät mit dem Code und versuch es dann noch einmal."), error: true)
            case .authenticationFailed:
                say(L("Not recognized. Nothing was started.", "Nicht erkannt. Es wurde nichts gestartet."), error: true)
            default: say(e.localizedDescription, error: true)
            }
            return false
        } catch { say(error.localizedDescription, error: true); return false }
    }

    /// The "Deploy with Face ID" action of a note: the list is read again first (a cold start shows the list of
    /// the last run, and a deploy pins the newest commit), then the usual confirmation opens; Face ID follows it.
    func deployFromNote(key: String) async {
        _ = await reload()
        guard let p = projects.first(where: { $0.key == key }) else {
            say(L("Project not found. Nothing was started.", "Projekt nicht gefunden. Es wurde nichts gestartet."), error: true)
            return
        }
        openKey = key
        guard p.group == .waiting || p.failed else {
            say(L("\(p.shownName) no longer waits. Nothing was started.", "\(p.shownName) wartet nicht mehr. Es wurde nichts gestartet."))
            return
        }
        confirmDeployKey = key
    }

    /// Several at once with one Face ID question (IDEEN-12 C54); each still follows its own build.
    func deployMany(_ ps: [PhoneProject]) async {
        let todo = ps.filter { running[$0.key] == nil }
        guard !todo.isEmpty else { return }
        if !demo {
            guard requireOnline() else { return }
            guard await authenticate(L("Deploy \(plural(todo.count, ("project", "Projekt"), ("projects", "Projekte")))", "\(plural(todo.count, ("project", "Projekt"), ("projects", "Projekte"))) deployen")) else { return }
        }
        // One Live Activity for the batch; each project still follows its own build.
        if todo.count > 1 { bundle(Set(todo.map(\.key)), title: L("Deploy all", "Alle deployen")) }
        await withTaskGroup(of: Void.self) { g in
            for p in todo { g.addTask { await self.deploy(p, authenticated: true) } }
        }
        // A deploy that never got as far as being followed counts as failed.
        for p in todo where batch?.result[p.key] == nil { batchEnded(p.key, ok: false) }
    }

    /// Several builds at once share one activity: iOS allows only a few.
    private struct Batch {
        var keys: Set<String>; let live: LiveDeploy; var result: [String: Bool] = [:]
        var ok: Int { result.values.filter { $0 }.count }
        @MainActor var words: String { LiveDeploy.batchWords(live: ok, failed: result.count - ok, total: keys.count) }
    }
    private var batch: Batch?
    /// The runs with an activity of their own.
    private var solo: [String: LiveDeploy] = [:]

    /// Puts these runs, and every run that has its own activity, into the shared one (made here if there is none).
    private func bundle(_ keys: Set<String>, title: String) {
        let all = keys.union(solo.filter(\.value.started).keys)
        if batch == nil {
            let live = LiveDeploy.startBatch(total: all.count, title: title)
            // Not started (off in iOS, or the app is in the background): the own activities stay.
            guard live.started else { return }
            batch = Batch(keys: all, live: live)
        } else {
            batch?.keys.formUnion(all)
            for k in keys { batch?.result[k] = nil }
        }
        for k in all { solo.removeValue(forKey: k)?.dismiss() }
        if let b = batch { b.live.update(b.words) }
    }

    /// The Live Activity of one run, or none while it belongs to a batch.
    private func activity(_ p: PhoneProject, rollback: Bool) -> LiveDeploy? {
        if batch != nil || solo.contains(where: { $0.key != p.key && $0.value.started }) {
            bundle([p.key], title: L("Several builds", "Mehrere Builds"))
            if batch?.keys.contains(p.key) == true { return nil }
        }
        let own = LiveDeploy.start(p, rollback: rollback)
        solo[p.key] = own
        return own
    }

    /// One run ended. The batch ends with its last one.
    private func batchEnded(_ key: String, ok: Bool) {
        solo[key] = nil
        guard var b = batch, b.keys.contains(key) else { return }
        b.result[key] = ok
        batch = b
        guard b.result.count == b.keys.count else { b.live.update(b.words); return }
        batch = nil
        let good = b.ok == b.keys.count
        b.live.finish(good ? .live : .failed, b.words, alert: !good && UIApplication.shared.applicationState != .active)
    }

    /// Settings → "Show builds started elsewhere": the running builds get a Live Activity when the app is open.
    /// Starting one needs the app on screen (no push). Each build once per launch. Starts no build.
    private var autoFollowed: Set<String> = []
    func followForeignBuilds() {
        guard UserDefaults.standard.bool(forKey: LiveDeploy.autoKey), !demo, LiveDeploy.enabled,
              UIApplication.shared.applicationState != .background else { return }
        let resumed = Set(FollowedRuns.fresh().map(\.key))    // resumeFollowed takes those
        for p in projects where p.building && running[p.key] == nil && !resumed.contains(p.key) {
            guard let id = p.latestId, autoFollowed.insert(id).inserted else { continue }
            Task { await followBuild(p) }
        }
    }

    func deploy(_ p: PhoneProject, authenticated: Bool = false) async {
        // Taken before Face ID: a second tap meanwhile must not start a second build.
        guard running[p.key] == nil else { return }
        running[p.key] = "starting"; defer { running[p.key] = nil; deployIds[p.key] = nil }
        // The demo deploys nothing: no device code needed (App Review devices may have none).
        if demo { await simulate(p, L("Deploy started (demo).", "Deploy gestartet (Demo)."), L("\(p.shownName) is live (demo).", "\(p.shownName) ist live (Demo).")); return }
        guard requireOnline() else { return }
        if !authenticated { guard await authenticate(L("Deploy \(p.shownName)", "\(p.shownName) deployen")) else { return } }
        guard await waitOutUndo(p) else { return }
        Haptics.play(.deploy)
        let started = Date()
        do {
            let id: String
            switch p.provider {
            case .vercel: id = try await vercel().deploy(p)
            case .render: id = try await Render(key: token(.render) ?? "").deploy(p)
            }
            say(L("Deploy of \(p.shownName) started.", "Deploy von \(p.shownName) gestartet."))
            await follow(p, id)
        } catch let e where deployMayHaveStarted(e) {
            // The request may have arrived although its answer did not (a lost connection, a 502 or 504 from a gateway):
            // look before calling it failed, so a second tap does not start a second build.
            if let id = try? await recentDeploy(p, since: started) {
                say(L("The answer got lost, but a deploy of \(p.shownName) runs. Following it.",
                      "Die Antwort ging verloren, aber ein Deploy von \(p.shownName) läuft. Er wird verfolgt."))
                await follow(p, id)
            } else { say(describe(e, p.provider), error: true) }
        } catch { say(describe(error, p.provider), error: true) }
    }

    private func recentDeploy(_ p: PhoneProject, since: Date) async throws -> String? {
        switch p.provider {
        case .vercel: try await vercel().recentDeploy(p, since: since)
        case .render: try await Render(key: token(.render) ?? "").recentDeploy(p, since: since)
        }
    }

    /// The build this app follows, else the newest attempt the list shows.
    /// A build that a push started (nobody pressed "Deploy" here): follow it like one started here, so the end is
    /// reported and the Live Activity runs (IDEEN-12 C20). Starts nothing; it only watches.
    func followBuild(_ p: PhoneProject) async {
        guard running[p.key] == nil, p.building, let id = p.latestId, !demo else { return }
        defer { running[p.key] = nil; deployIds[p.key] = nil }
        await follow(p, id)
    }

    /// At launch: the deploys that were followed when the app was killed are followed again (their Live Activity is kept).
    func resumeFollowed() async {
        guard !demo else { return }
        for run in FollowedRuns.fresh() {
            // A project that is gone: its run and its activity end. A run another window already follows keeps its record.
            guard let p = projects.first(where: { $0.key == run.key }) else { FollowedRuns.remove(run.key); LiveDeploy.end(key: run.key); continue }
            guard running[p.key] == nil else { continue }
            Task {
                defer { running[p.key] = nil; deployIds[p.key] = nil }
                guard run.rollback == true else { await follow(p, run.id, since: run.started); return }
                if run.byTarget == true { await followTarget(p, run.id, sha: run.sha, since: run.started) }
                else { await follow(p, run.id, since: run.started, rollback: true, sha: run.sha) }
            }
        }
    }

    func buildId(_ p: PhoneProject) -> String? { deployIds[p.key] ?? (p.building ? p.latestId : nil) }

    /// Keys of followed deploys the person canceled in the app: their "canceled" end is not a failure.
    private var userCanceled: Set<String> = []

    /// "Cancel" on the Live Activity; after a cold start the list may still be on its way.
    func cancelFromActivity(_ key: String) async {
        // A saved list from before the deploy does not know it runs yet: read again when no build id is known.
        if !projects.contains(where: { $0.key == key }) || projects.first(where: { $0.key == key }).map({ buildId($0) == nil }) == true { await reload() }
        guard let p = projects.first(where: { $0.key == key }), buildId(p) != nil else {
            say(L("No running build to cancel.", "Kein laufender Build zum Abbrechen.")); return
        }
        await cancelBuild(p)
    }

    func cancelBuild(_ p: PhoneProject) async {
        guard let id = buildId(p) else { return }
        if demo { say(L("Build of \(p.shownName) canceled (demo).", "Build von \(p.shownName) abgebrochen (Demo).")); return }
        guard requireOnline() else { return }
        guard await authenticate(L("Cancel the build of \(p.shownName)", "Build von \(p.shownName) abbrechen")) else { return }
        // Marked before the cancel goes out: the followed deploy may see "canceled" before this call returns.
        let followed = running[p.key] != nil
        if followed { userCanceled.insert(p.key) }
        do {
            switch p.provider {
            case .vercel: try await vercel().cancel(id)
            case .render: try await Render(key: token(.render) ?? "").cancel(p, id)
            }
            say(L("Build of \(p.shownName) canceled.", "Build von \(p.shownName) abgebrochen."))
            if !followed { await reload() }    // a followed deploy ends its loop itself ("canceled" by this mark, not a failure)
        } catch { userCanceled.remove(p.key); say(describe(error, p.provider), error: true) }
    }

    func rollbackTarget(_ p: PhoneProject) async -> RollbackTarget? {
        if demo {
            return RollbackTarget(id: "demo", sha: p.liveSha.map { String($0.prefix(7)) }, title: p.liveMsg, at: p.liveAt?.addingTimeInterval(-86400))
        }
        do {
            switch p.provider {
            case .vercel: return try await vercel().rollbackTarget(p)
            case .render: return try await Render(key: token(.render) ?? "").rollbackTarget(p)
            }
        } catch { say(describe(error, p.provider), error: true); return nil }
    }

    func rollback(_ p: PhoneProject, to target: RollbackTarget) async {
        guard running[p.key] == nil else { return }
        running[p.key] = "rollback"; defer { running[p.key] = nil; deployIds[p.key] = nil }
        if demo { await simulate(p, L("Rolling back (demo).", "Wird zurückgerollt (Demo)."), L("Rolled back (demo).", "Zurückgerollt (Demo).")); return }
        guard requireOnline() else { return }
        guard await authenticate(L("Roll back \(p.shownName)", "\(p.shownName) zurückrollen")) else { return }
        Haptics.play(.rollback)
        do {
            switch p.provider {
            case .vercel:
                let v = try await vercel()
                try await v.rollback(p, to: target.id)
                say(L("\(p.shownName) is rolling back.", "\(p.shownName) wird zurückgerollt."))
                await followTarget(p, target.id, sha: target.sha)
            case .render:
                let r = Render(key: token(.render) ?? "")
                let id = try await r.rollback(p, to: target.id)
                say(L("\(p.shownName) is rolling back.", "\(p.shownName) wird zurückgerollt."))
                if let id { await follow(p, id, rollback: true, sha: target.sha) } else {
                    // No id to follow: wait for the old commit to be live again (Render builds it anew), at most 5 minutes.
                    await followTarget(p, target.id, sha: target.sha)
                }
            }
        } catch { say(describe(error, p.provider), error: true) }
    }

    /// A rollback without a deploy of its own to watch: done when the target is what is live, at most 5 minutes.
    /// Vercel moves the domain to the old deploy; Render without an id builds the old commit anew.
    private func followTarget(_ p: PhoneProject, _ target: String, sha: String?, since: Date? = nil) async {
        await follow(p, target, since: since, rollback: true, limit: 5 * 60, byTarget: true, sha: sha) {
            switch p.provider {
            case .vercel: return try await self.vercel().productionId(p) == target ? "ready" : "rollback"
            case .render:
                guard let sha else { return "unknown" }
                return try await Render(key: self.token(.render) ?? "").liveCommit(p) == sha ? "live" : "rollback"
            }
        }
    }

    /// Render: pause, resume or restart, after Face ID.
    func serviceAction(_ p: PhoneProject, _ a: RenderAction) async {
        guard p.provider == .render, running[p.key] == nil else { return }
        running[p.key] = "service"; defer { running[p.key] = nil }
        if demo { say("\(p.shownName): \(a.done) (demo)."); return }
        guard requireOnline() else { return }
        guard await authenticate(a.title.replacingOccurrences(of: " …", with: "") + ": " + p.shownName) else { return }
        do {
            try await Render(key: token(.render) ?? "").service(p, a)
            say("\(p.shownName): \(a.done).")
            try? await Task.sleep(for: .seconds(2)); await reload()
        } catch { say(describe(error, p.provider), error: true) }
    }

    /// Render: auto-deploy off ("every push builds" is what costs build minutes) or back on, after Face ID.
    /// Vercel is not offered here: switching it off there disconnects Git, which the Mac app does and remembers the repo for.
    func setAutoDeploy(_ p: PhoneProject, on: Bool) async {
        guard p.provider == .render, running[p.key] == nil else { return }
        running[p.key] = "service"; defer { running[p.key] = nil }
        let word = on ? L("on", "an") : L("off", "aus")
        if demo { say(L("\(p.shownName): auto-deploy \(word) (demo).", "\(p.shownName): Auto-Deploy \(word) (Demo).")); return }
        guard requireOnline() else { return }
        guard await authenticate(on ? L("Turn on auto-deploy: \(p.shownName)", "Auto-Deploy einschalten: \(p.shownName)")
                                    : L("Turn off auto-deploy: \(p.shownName)", "Auto-Deploy abschalten: \(p.shownName)")) else { return }
        do {
            try await Render(key: token(.render) ?? "").setAutoDeploy(p, on: on)
            say(L("\(p.shownName): auto-deploy \(word).", "\(p.shownName): Auto-Deploy \(word)."))
            await reload()
        } catch { say(describe(error, p.provider), error: true) }
    }

    // MARK: History and build logs (read only)

    /// `quiet`: a failure is not shown as a toast (the caller only wants the numbers, e.g. the typical build time).
    /// Offline or failing, the last list read is returned (metadata only: ids, states, times, commit titles), not nothing.
    func history(_ p: PhoneProject, quiet: Bool = false, failed: (() -> Void)? = nil) async -> [DeployRecord]? {
        if demo { return DemoData.history(p) }
        do {
            let r: [DeployRecord]
            switch p.provider {
            case .vercel: r = try await vercel().history(p)
            case .render: r = try await Render(key: token(.render) ?? "").history(p)
            }
            HistoryCache.save(r, for: p.key)
            return r
        } catch {
            failed?()
            if let old = HistoryCache.load(p.key) { return old }
            if !quiet { say(describe(error, p.provider), error: true) }
            return nil
        }
    }

    /// The log of one deploy (else the newest attempt), masked before it is kept, shown or copied.
    /// Not masked means not shown: the raw text is never returned.
    func buildLog(_ p: PhoneProject, _ d: DeployRecord?) async -> BuildLog {
        let wanted = d?.id ?? p.latestId
        // Offline the saved copy at once, not after a minute of waiting for a connection.
        if !demo, offline, let saved = LogCache.load(p.key, deploy: wanted) { return saved }
        var read = d?.id ?? p.latestId
        let raw: [String]
        do {
            if demo { raw = DemoData.log(p) } else {
                switch p.provider {
                case .vercel:
                    guard let id = d?.id ?? p.latestId else { return .init(problem: L("No deploy to read.", "Kein Deploy zum Lesen.")) }
                    raw = try await vercel().buildLog(id)
                case .render:
                    let r = Render(key: token(.render) ?? "")
                    var pick = d
                    if pick == nil { pick = try await r.history(p, limit: 1).first }
                    guard let d = pick else {
                        return .init(problem: L("No deploy to read.", "Kein Deploy zum Lesen."))
                    }
                    read = d.id
                    raw = try await r.buildLog(p, d)
                }
            }
        } catch { return LogCache.load(p.key, deploy: wanted) ?? .init(problem: describe(error, p.provider)) }
        guard let masked = LogMask.mask(raw) else {
            return .init(problem: L("The log cannot be masked on this device, so it is not shown.",
                                    "Das Log kann auf diesem Gerät nicht maskiert werden, daher wird es nicht gezeigt."))
        }
        if masked.isEmpty { return .init(problem: L("\(p.provider.rawValue) has no log lines for this deploy.", "\(p.provider.rawValue) hat keine Log-Zeilen zu diesem Deploy.")) }
        let ex = LogMask.excerpt(masked)
        let log = BuildLog(lines: ex.lines, errorAt: ex.errorAt, full: String(masked.joined(separator: "\n").suffix(60_000)))
        if !demo, ex.errorAt != nil, d?.failed ?? p.failed, let read { LogCache.save(log, project: p.key, deploy: read) }
        return log
    }

    // MARK: Read-only extras (pull requests, previews, build time)

    func openPulls(_ p: PhoneProject) async throws -> [OpenPull] {
        if demo { return DemoData.pulls(p) }
        guard let repo = p.repo, let branch = p.branch else { return [] }
        return try await GitHub(token: token(.github)).openPulls(repo: repo, branch: branch)
    }
    func previews(_ p: PhoneProject) async throws -> [PreviewDeploy] {
        if demo { return DemoData.previews() }
        return try await vercel().previews(p)
    }
    func buildTime(since: Date) async throws -> BuildUsage {
        if demo { return DemoData.usage() }
        return try await vercel().buildTime(since: since)
    }

    func vercel() async throws -> Vercel {
        let v = token(.vercel) ?? ""
        return Vercel(token: v, team: try await vercelTeam(v).id)
    }

    private func status(_ p: PhoneProject, _ id: String) async throws -> String {
        switch p.provider {
        case .vercel: try await vercel().status(id)
        case .render: try await Render(key: token(.render) ?? "").status(p, id)
        }
    }

    /// Polls (every 6 s, later 15 s and 30 s, see PollEvery) until the deploy ends, at most 20 minutes. When the app goes to the
    /// background meanwhile, iOS gives it some more time (and on iOS 26 a progress in the system),
    /// and the end comes as a notification.
    private func follow(_ p: PhoneProject, _ id: String, since: Date? = nil, rollback: Bool = false, limit: TimeInterval = 20 * 60,
                        byTarget: Bool = false, sha: String? = nil, check: (() async throws -> String)? = nil) async {
        deployIds[p.key] = rollback ? nil : id
        running[p.key] = rollback ? "rollback" : "queued"
        // Kept while this loop runs: an app that is killed meanwhile follows the deploy again at its next launch.
        FollowedRuns.add(key: p.key, id: id, rollback: rollback, byTarget: byTarget, sha: sha, now: since ?? Date())
        // Cleared when this follow ends, however it ends: a cancel mark that was never used (the deploy finished first)
        // must not make a later canceled build of this project look like the person's own cancel.
        defer { FollowedRuns.remove(p.key); userCanceled.remove(p.key) }
        let keep = KeepAlive.start(title: rollback ? L("Rolling back \(p.shownName)", "\(p.shownName) wird zurückgerollt") : L("Deploying \(p.shownName)", "\(p.shownName) wird deployt"),
                                   subtitle: p.provider.rawValue)
        let live = activity(p, rollback: rollback)
        // After a restart the clock goes on where it was: progress and the 20 minutes do not begin again.
        let start = min(since ?? Date(), Date()), end = start.addingTimeInterval(limit)
        // The usual build time of this project, from its history: the progress bar is not a guess of five minutes.
        let typical = BuildTime.typical(await history(p, quiet: true) ?? [])
        var outcome: String?, ok = false, failed = false, replaced = false, lastError: String?
        var canceledByUser = false, canceledByOthers = false
        // The person may never have been asked: the end of this deploy is reported to them in the background.
        // The system question comes after our own sentence (an alert in the window), not in the middle of the deploy.
        if await Notes.needsAsk, !UserDefaults.standard.bool(forKey: "notesAskDeclined") { askNotes = true }
        // One more look when the time is up: an app that was held back a long while reads the state before giving up.
        var last = false
        while !last && !Task.isCancelled {
            last = Date() >= end
            if !last { try? await Task.sleep(for: .seconds(PollEvery.seconds(elapsed: Date().timeIntervalSince(start)))) }
            let s: String
            do { s = try await (check ?? { try await self.status(p, id) })().lowercased() }
            catch {
                switch PollFailure.decide(error, elapsed: Date().timeIntervalSince(start)) {
                case .stop:
                    // A refused key (401, 403) or a deploy that is gone will not get better in 20 minutes of polling.
                    outcome = "\(p.shownName): " + describe(error, p.provider)
                case .wait(let s):
                    // Rate limited: keep quiet until the limit is free (at most to the end of this follow).
                    lastError = explain(error)
                    if last { break }
                    try? await Task.sleep(for: .seconds(min(s, max(0, end.timeIntervalSinceNow))))
                    continue
                case .retry:
                    lastError = explain(error)
                    if last { break }
                    continue
                }
                break
            }
            lastError = nil
            if !rollback { running[p.key] = s }
            keep.update(PhoneProject.stateWord(s), fraction: BuildTime.fraction(elapsed: Date().timeIntervalSince(start), typical: typical))
            live?.update(rollback ? PhoneProject.stateWord("rollback") : PhoneProject.stateWord(s) + ActivityWords.usual(typical), expected: typical)
            if ["ready", "live", "succeeded"].contains(s) {
                // After an Instant Rollback a ready deploy keeps no domain until one is promoted (Vercel docs).
                if !rollback, p.provider == .vercel, await stagedOnly(id) {
                    outcome = L("\(p.shownName) is built but not live: after a rollback, Vercel keeps the old deploy until you promote this one in the dashboard.",
                                "\(p.shownName) ist gebaut, aber nicht live: Nach einem Zurückrollen behält Vercel den alten Deploy, bis du diesen im Dashboard beförderst.")
                    failed = true; break
                }
                ok = true
                outcome = rollback ? L("\(p.shownName) is rolled back.", "\(p.shownName) ist zurückgerollt.") : L("\(p.shownName) is live.", "\(p.shownName) ist live.")
                break
            }
            // Render: a newer deploy took over ("deactivated"). Not a failure of this one.
            if s == "deactivated" && !rollback {
                outcome = "\(p.shownName): \(PhoneProject.stateWord(s))"; replaced = true; break
            }
            // The person canceled it here: that is what they wanted, not a failure.
            if ["cancelled", "canceled"].contains(s) && userCanceled.contains(p.key) {
                userCanceled.remove(p.key)
                outcome = L("Build of \(p.shownName) canceled.", "Build von \(p.shownName) abgebrochen."); canceledByUser = true; break
            }
            // Canceled in the dashboard or by a colleague: neutral like `DeployRule.failed`, not a red failure.
            if !rollback && ["cancelled", "canceled"].contains(s) {
                outcome = L("Build of \(p.shownName) was canceled by someone else.", "Build von \(p.shownName) wurde von jemand anderem abgebrochen.")
                canceledByOthers = true; break
            }
            if PhoneProject.failedStates.contains(s) || ["deactivated", "cancelled", "canceled"].contains(s) {
                outcome = "\(p.shownName): \(PhoneProject.stateWord(s))"; failed = true; break
            }
        }
        let text = outcome ?? L("\(p.shownName): no final state after \(Int(limit / 60)) minutes. Check it on \(p.provider.rawValue).",
                                "\(p.shownName): nach \(Int(limit / 60)) Minuten kein Endstand. Prüfe es bei \(p.provider.rawValue).")
            + (lastError.map { " (\($0))" } ?? "")
        say(text, error: !ok && !replaced && !canceledByUser && !canceledByOthers, project: p.key)
        lastOwn[p.key] = (text.replacingOccurrences(of: "\(p.shownName): ", with: ""), ok, Date())
        keep.finish(success: ok || canceledByUser || canceledByOthers)
        let away = UIApplication.shared.applicationState != .active
        // A failed build lights up the lock screen.
        live?.finish(ok ? .live : canceledByUser || canceledByOthers ? .unknown : failed ? .failed : .unknown,
                    ok ? (rollback ? ActivityWords.rolledBack(to: sha) : L("Live", "Live")) : canceledByUser || canceledByOthers ? L("Canceled", "Abgebrochen")
                       : failed ? text.replacingOccurrences(of: "\(p.shownName): ", with: "")
                       : L("No final state", "Kein Endstand"),
                    alert: failed && away, about: p.shownName)
        batchEnded(p.key, ok: ok)
        // One note per project replaces the last good news; an end that is not good stays (it has its own id).
        // A cancel the person made themselves needs none.
        if away && !canceledByUser {
            let cause = failed && !rollback ? await noteCause(p, DeployRecord(id: id, state: "ERROR", at: start, finishedAt: Date()), until: Date().addingTimeInterval(5)) : nil
            await Notes.post(text, project: p.key, projectName: p.shownName, id: ok || replaced || canceledByOthers ? nil : (failed ? "failed:" : "deploy-") + "\(p.key)-\(Int(Date().timeIntervalSince1970))", detail: cause)
        }
        await reload()
    }

    /// True when the ready deploy still has no production traffic after about 30 s. READY and the domain
    /// assignment are separate steps, so one look right after READY could be too early.
    private func stagedOnly(_ id: String) async -> Bool {
        for attempt in 0..<6 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(6)) }
            guard let s = try? await vercel().readySubstate(id) else { return false }   // unknown: do not alarm
            if s.uppercased() != "STAGED" { return false }
        }
        return true
    }

    /// The first error line and the likely cause, for a failure note. Nil when names are hidden (a log names
    /// things), when the log has nothing to say or does not come before `until` (the background time is short).
    private func noteCause(_ p: PhoneProject, _ record: DeployRecord?, until: Date) async -> String? {
        let left = until.timeIntervalSinceNow
        guard !Self.hideNames, left > 0 else { return nil }
        return await withTaskGroup(of: String?.self) { g in
            g.addTask {
                let log = await self.buildLog(p, record)    // masked, or no lines at all
                return NoteCause.line(lines: log.lines, errorAt: log.errorAt, german: appIsGerman)
            }
            g.addTask { try? await Task.sleep(for: .seconds(left)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    private func simulate(_ p: PhoneProject, _ start: String, _ done: String) async {
        running[p.key] = "building"; say(start)
        let live = activity(p, rollback: false)
        live?.update(PhoneProject.stateWord("building"))
        try? await Task.sleep(for: .seconds(3))
        live?.finish(.live, L("Live (demo)", "Live (Demo)"))
        batchEnded(p.key, ok: true)
        if let i = projects.firstIndex(where: { $0.key == p.key }) {
            projects[i].liveSha = projects[i].headSha; projects[i].latestState = p.provider == .vercel ? "READY" : "live"
            projects[i].liveState = projects[i].latestState; projects[i].pendingCommits = 0; projects[i].pendingPRs = 0
            projects[i].pendingTitles = []
        }
        running[p.key] = nil
        say(done)
        writeSnapshot()
    }

    // MARK: Widget snapshot, badge and notifications

    func makeSnapshot() -> DeploySnapshot {
        let rows: [DeploySnapshot.Project] = projects.compactMap { p in
            guard let s = p.snapshotStatus else { return nil }
            // Building or failed: since the attempt started, not since what is live. No commit text: no widget shows it.
            return .init(name: p.shownName, platform: p.provider.rawValue, status: s, commits: p.pendingCommits ?? 0,
                         prs: p.pendingPRs ?? 0, since: s == .waiting ? p.oldestPendingAt : (p.latestAt ?? p.liveAt),
                         message: nil, key: p.key)
        }
        let order: [DeploySnapshot.Project.Status: Int] = [.building: 0, .failed: 1, .waiting: 2]
        let sorted = rows.sorted { (order[$0.status] ?? order.count, -$0.prs, $0.name) < (order[$1.status] ?? order.count, -$1.prs, $1.name) }
        // The saving is the Mac app's figure (handed over with the keys, a month's worth); without it the widget hides the line (IDEEN-12 C37).
        let saving: DeploySnapshot.Saving? = {
            guard !demo, !ignoreLink, let m = linked?.savingPerMonth, m > 0 else { return nil }
            return .init(before: m / 30, after: 0)
        }()
        return DeploySnapshot(at: loadedAt ?? Date(), demo: demo, waitingProjects: waiting.count,
                              waitingCommits: waiting.reduce(0) { $0 + ($1.pendingCommits ?? 0) }, waitingPRs: waitingPRs,
                              building: rows.filter { $0.status == .building }.count,
                              failed: rows.filter { $0.status == .failed }.count, byPlatform: DeploySnapshot.platformCounts(rows), saving: saving, projects: Array(sorted.prefix(10)),
                              language: appLanguage, connected: demo || hasAccount,
                              catalog: Self.hideNames ? nil : projects.map { .init(key: $0.key, name: $0.name, platform: $0.provider.rawValue) },
                              upToDate: projects.filter(\.upToDate).count, liveAt: projects.compactMap(\.liveAt).max())
    }

    /// The widget is reloaded only when what it shows changed, or its time is 15 minutes old:
    /// each reload counts against the widget's daily budget.
    func writeSnapshot() {
        QuickActions.update(projects)
        Spotlight.index(projects, demo: demo)
        guard let url = DeploySnapshot.groupURL else { return }
        let snap = makeSnapshot()
        let old = DeploySnapshot.read(url)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // After the first unlock (the widget reads it with the phone locked), and out of backups, like the last list.
        try? DeploySnapshot.encoder.encode(snap).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var res = url, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? res.setResourceValues(v)
        // Widget reloads have a daily budget: only when the picture changed, or every 15 minutes so its
        // "as of" time stays true.
        let last = UserDefaults.standard.object(forKey: "widgetReloadAt") as? Date ?? .distantPast
        if !(old?.sameShown(as: snap) ?? false) || Date().timeIntervalSince(last) > 15 * 60 {
            UserDefaults.standard.set(Date(), forKey: "widgetReloadAt")
            WidgetCenter.shared.reloadAllTimelines()    // both widgets read the same snapshot
            ControlCenter.shared.reloadAllControls()
        }
    }

    /// The number on the app icon: waiting PRs, when notifications are on.
    func updateBadge() async {
        let on = UserDefaults.standard.bool(forKey: "notify")
        let n = UserDefaults.standard.bool(forKey: "badgeFailed") ? projects.filter(\.failed).count : waitingPRs
        try? await UNUserNotificationCenter.current().setBadgeCount(on && !demo ? n : 0)
    }

    /// After a background refresh: a note for what newly failed or newly waits. Only local notifications.
    func notifyChanges(from before: [PhoneProject]) async {
        guard UserDefaults.standard.bool(forKey: "notify") else { return }
        let old = Dictionary(before.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // A provider with no rows before (a new key, or a run that failed) has nothing to compare with:
        // all its projects would look new.
        let seen = Set(before.map(\.provider))
        var events: [(id: String, key: String, text: String)] = []
        // Good news too: a project that failed before and is fine now ("is live again").
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) {
            let o = old[p.key]
            if p.failed && !(o?.failed ?? false) { events.append(("failed:" + p.key, p.key, L("\(p.shownName) failed", "\(p.shownName) fehlgeschlagen"))) }
            else if (o?.failed ?? false) && !p.failed && !p.building && p.liveState != nil {
                events.append(("recovered:" + p.key, p.key, L("\(p.shownName) is live again", "\(p.shownName) ist wieder live")))
            }
            // A build that ran and is now live: the news that a push or deploy is through (IDEEN-12 C22).
            else if (o?.building ?? false) && !p.building && !p.failed && p.liveState != nil && !p.canceled {
                events.append(("live:" + p.key, p.key, L("\(p.shownName) is live", "\(p.shownName) ist live")))
            }
            else if p.group == .waiting && o?.group != .waiting {
                // A migration in a big queue: say so, and that smaller steps are safer (it never stops a deploy).
                let text = DeployWarnings.migrationInBigQueue(p)
                    ? L("\(p.shownName) is waiting: a database migration among many changes. Deploy in parts?",
                        "\(p.shownName) wartet: eine Datenbank-Migration unter vielen Änderungen. In Teilen deployen?")
                    : L("\(p.shownName) is waiting", "\(p.shownName) wartet")
                events.append(("waiting:" + p.key, p.key, text))
            }
        }
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) && QueueAlarm.stuck(state: p.latestState, since: p.latestAt) {
            events.append(("queued:" + p.key, p.key, L("\(p.shownName) has been queued for 30 minutes", "\(p.shownName) ist seit 30 Minuten in der Warteschlange")))
        }
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) && p.group == .waiting && StaleWaiting.stale(oldestPendingAt: p.oldestPendingAt) {
            events.append(("stale:" + p.key, p.key, L("\(p.shownName) has waited for over a day", "\(p.shownName) wartet seit über einem Tag")))
        }
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) && FailureReminder.due(failed: p.failed, since: p.latestAt) {
            events.append(("reminder:" + p.key, p.key, L("\(p.shownName) is still failing", "\(p.shownName) schlägt weiter fehl")))
        }
        let d = UserDefaults.standard
        if !events.isEmpty { d.set(Date(), forKey: RefreshPlan.changedKey) }
        let failuresOnly = d.bool(forKey: NoteChoice.failuresOnlyKey) || FocusNotes.failuresOnly()
        let muted = d.stringArray(forKey: NoteChoice.mutedKey) ?? [], hidden = Snooze.active(), quiet = QuietHours.active()
        events.removeAll { !NoteChoice.wanted(id: $0.id, key: $0.key, failuresOnly: failuresOnly, muted: muted, hidden: hidden[$0.key] != nil, quiet: quiet) }
        // Once per deploy, marked only when it is really told.
        events.removeAll { e in e.id.hasPrefix("reminder:") && (Notes.muted || !FailureReminder.take(projects.first { $0.key == e.key }?.latestId ?? e.key)) }
        events.removeAll { e in e.id.hasPrefix("stale:") && (Notes.muted || !StaleWaiting.take(e.key)) }
        events.removeAll { e in e.id.hasPrefix("queued:") && (Notes.muted || !QueueAlarm.take(projects.first { $0.key == e.key }?.latestId ?? e.key)) }
        guard !events.isEmpty else { return }
        // A few: one note each, with a fixed id, so the same news replaces itself instead of piling up.
        // Many: one summary that says how many more there are.
        if events.count <= 3 {
            let causeBy = Date().addingTimeInterval(5)    // for all of them together
            for e in events {
                let p = projects.first { $0.key == e.key }
                var cause: String?
                if let p, e.id.hasPrefix("failed:"), !Notes.muted { cause = await HTTP.$inBackground.withValue(true) { await noteCause(p, nil, until: causeBy) } }
                if let cause, e.id.hasPrefix("failed:") { CauseMemo.set(e.key, cause.components(separatedBy: "\n").last ?? cause) }
                await Notes.post(e.text, project: e.key, projectName: p?.shownName, id: e.id, news: true, detail: cause)
            }
        } else {
            let more = events.count - 3
            await Notes.post(events.prefix(3).map(\.text).joined(separator: " · ") + " · " + L("+\(more) more", "+\(more) weitere"),
                             project: nil, id: "summary", news: true)
        }
    }
}
