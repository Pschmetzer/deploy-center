// Deploy Center for iPhone — The state: projects from Vercel, Render and GitHub, deploys and rollbacks.
// Everything goes from this phone straight to the person's own accounts. There is no server of ours.

import Foundation
import LocalAuthentication
import Network
import UIKit
import UserNotifications
import WidgetKit

@MainActor
final class PhoneStore: ObservableObject, DeployStage {
    @Published var projects: [PhoneProject] = [] { didSet { mixedHosts = Set(projects.map(\.provider)).count > 1 } }
    /// Projects on both hosts: worked out once per list, not once per row.
    private(set) var mixedHosts = false
    @Published var loading = false
    @Published var loadedAt: Date?
    @Published var errors: [String] = []
    /// Providers whose newest read failed: their rows are the last ones read successfully.
    @Published var stale: Set<ProviderKind> = []
    @Published var running: [String: String] = [:]      // project key → state of the deploy being followed
    /// The end of the last deploy started here, per project key: stays in the detail after the message has gone.
    @Published var lastOwn: [String: (text: String, ok: Bool, at: Date, id: String)] = [:]
    @Published var message: String? {
        // A note that came while an error stood is shown once the error is closed (IDEEN-74 ui 1610).
        didSet {
            if message == nil, let q = queued {
                queued = nil
                if Date().timeIntervalSince(q.at) < 60 { say(q.text, project: q.project, success: q.success) }
            }
        }
    }
    /// The note that waits behind a standing error.
    var queued: (text: String, project: String?, success: Bool, at: Date)?
    @Published var messageIsError = false
    /// The note offers "Reload": an answer got lost, so the list may be behind.
    @Published var messageOffersReload = false
    /// The note offers "Try again" for a deploy whose Face ID was canceled: the project whose question opens again.
    @Published var messageRetryKey: String?
    /// The last `authenticate` ended with a cancel, and its note is the one shown.
    var authCanceled = false
    /// The project whose deploy waits out the undo window (IDEEN-72 C61); clearing it takes the deploy back.
    /// The deploys waiting out the undo window, oldest first; each starts unless its key is taken out.
    @Published var undoKeys: [String] = []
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
    /// A failure note asked to roll this project back: the window opens the rollback question (never the rollback itself).
    @Published var rollbackKey: String?
    /// The window that shows the log of `logKey`: with two Stage Manager windows only one opens it.
    @Published var logWindow: UUID?
    /// Nil outside "Deploy all"; false until the batch has vibrated once, then true.
    var batchHaptic: Bool?
    /// The iCloud Keychain item was read once (off the main thread); until then "no account" is not sure.
    @Published var booted = false
    @Published var demo: Bool {
        didSet {
            // allowDemoMode (MDM): every way into the demo ends here.
            if demo, let why = ManagedConfig.current.refusal(.demoMode) { demo = false; say(why, error: true) }
            UserDefaults.standard.set(demo, forKey: "demo"); Task { await reload() }
        }
    }
    /// "Do not use the Mac's keys on this iPhone": a local choice, the Mac keeps sharing them.
    /// Also set by "Remove all keys from this device", until the person connects again.
    @Published var ignoreLink: Bool {
        didSet { UserDefaults.standard.set(ignoreLink, forKey: "ignoreLink"); Task { await reload() } }
    }
    /// Set from the switch "Lock the app": the list stays covered until Face ID passes.
    @Published var locked = false
    /// No network path: loads are skipped instead of waiting for three time-outs.
    @Published var offline = false
    /// Names of projects whose deploy was refused because this phone was offline; emptied by the "back online" hint.
    var missedOffline: [String] = []
    /// A key was refused (401/403) in the last load: the list offers the settings.
    @Published var keyRefused = false
    /// Counts "remove everything": each window forgets its selected project then (IDEEN-74 ui 1483).
    @Published var wipeSerial = 0
    /// A search a link or a quick action asked for (deploycenter://search?q=…); the list takes it and clears it.
    @Published var searchRequest: String?
    /// The part of the settings to show when they open (`SettingsPart`); cleared once shown.
    @Published var settingsSection: String?
    /// When the newest deploy in the undo window starts, for the countdown in its bar.
    @Published var undoUntil: Date?
    /// The note says something went well ("is live"): only then the success haptic (IDEEN-74 ui 1549).
    @Published var messageIsSuccess = false
    /// "Show for this recording" (after Face ID): the recording cover stays away until the recording ends (IDEEN-74 ui 1624).
    @Published var showWhileCaptured = false
    /// False right after "Lock now": the lock cover does not ask Face ID by itself that once.
    var askOnLock = true
    /// A page to open: from a note about no project or a quick action (`AppPage`); the window clears it.
    @Published var openPage: String?
    /// The hosts that refused their key in the last load, for the note (IDEEN-74 ui 1592).
    var refusedBy: [String] = []

    enum TokenKey: String, CaseIterable {
        case vercel, vercelTeam, render, github
        /// The host it belongs to, as allowedProviders names it.
        var provider: String { self == .vercelTeam ? "vercel" : rawValue }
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

    var deployIds: [String: String] = [:]       // project key → id of the deploy being followed

    /// One store for the app and the background refresh, so what the background read shows up on return.
    static let shared = PhoneStore()
    let path = NWPathMonitor()
    static let wifiOnlyKey = "backgroundWifiOnly"
    /// The background refresh skips Low Data Mode, and a costly network (cellular, hotspot) when "Wi-Fi only" is on (IDEEN-74 I670, I737).
    var backgroundAllowed: Bool {
        let p = path.currentPath
        return NetGuard.backgroundAllowed(expensive: p.isExpensive, constrained: p.isConstrained, wifiOnly: UserDefaults.standard.bool(forKey: Self.wifiOnlyKey))
    }

    private init() {
        #if DEBUG
        let argDemo = ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        let argDemo = false
        #endif
        let d = UserDefaults.standard
        // allowDemoMode (MDM): a demo left on ends here, also in the setting that Siri and Shortcuts read.
        let demoRefused = ManagedConfig.current.refusal(.demoMode) != nil
        if demoRefused { d.set(false, forKey: "demo") }
        demo = !demoRefused && (argDemo || d.bool(forKey: "demo"))
        // "ignoreMacLink" was the key of the switch before it and "Remove all keys" became one setting.
        ignoreLink = d.bool(forKey: "ignoreLink") || d.bool(forKey: "ignoreMacLink")
        locked = Self.lockOnOpen && !demo
        // The last state at once, then the network: the list is never empty only because it is loading.
        if !demo, let last = Background.loadLast() { projects = Self.sorted(last.projects.filter(ManagedConfig.current.lists)); loadedAt = last.at }
        path.pathUpdateHandler = { p in
            let off = p.status != .satisfied
            Task { @MainActor in
                let store = PhoneStore.shared
                guard store.offline != off else { return }
                store.offline = off
                // Back online after a skipped load: read again.
                if !off && Keychain.mayRead(inBackground: UIApplication.shared.applicationState == .background)
                    && store.hasAccount && !store.demo { await store.reload() }
                // The deploys that did not start while offline are named once, so nobody thinks they went out.
                if !off, let text = OfflineMissed.note(store.missedOffline) { store.missedOffline = []; store.say(text) }
            }
        }
        path.start(queue: DispatchQueue(label: "app.deploycenter.ios.path"))
    }

    /// The keys the Mac app handed over through iCloud Keychain (shared/PhoneLink.swift), if any.
    @Published var linked: LinkedKeys?
    /// The Macs that handed over keys, and the one whose keys, feed and autopilot state are used.
    @Published var linkedMacs: [PhoneLink.MacLink] = []
    @Published var linkedMac: String?
    static let linkedMacKey = "linkedMac"
    /// The person picks a Mac: its keys and figures from now on.
    func chooseMac(_ id: String) {
        UserDefaults.standard.set(id, forKey: Self.linkedMacKey)
        Task { await refreshLink(); teamCache = nil; await reload() }
    }
    /// What the Mac's autopilot did last (speed mode, backlog, disk, Claude limit); nil without the iPhone link.
    @Published var autopilot: PhoneLink.AutopilotState?
    /// What the Mac adds (costs, freeze window, on call, domains); nil without the link or an old Mac.
    @Published var feed: PhoneFeed?
    /// Open security alerts by repository, read only for `is:vulnerable`; `counts` nil: asked, not known.
    @Published var alertsByRepo: [String: (counts: SupplyChain.Alerts?, at: Date)] = [:]
    func alerts(of p: PhoneProject) -> SupplyChain.Alerts? { p.repo.flatMap { alertsByRepo[$0]?.counts } }
    /// Whether approvals are missing, by project key and commit, for the badge (PhoneStoreGate.approvalsOpen).
    var approvalsSeen: [String: (open: Bool, at: Date)] = [:]
    /// The sensitive clients opened with Face ID in this session, in lower case (TenantViews.swift).
    @Published var openedClients: Set<String> = []
    /// The page "Waiting for your approval" (ApprovalInboxView.swift).
    @Published var inbox = ApprovalInboxState()

    var hasAccount: Bool { token(.vercel) != nil || token(.render) != nil }
    /// A key typed (or scanned) on this phone wins; otherwise the one from the Mac. A host the MDM's allowedProviders
    /// leaves out gets none: its key is not used (DC-P007).
    func token(_ k: TokenKey) -> String? { ManagedConfig.current.providerAllowed(k.provider) ? ownToken(k) ?? linkedToken(k) : nil }
    /// The Vercel team goes with the token it belongs to: a token typed here never goes out with the Mac's team.
    func vercelTeamToken() -> String? { ownToken(.vercel) != nil ? ownToken(.vercelTeam) : linkedToken(.vercelTeam) }

    /// The keychain is read once per key, not on every redraw. A failed read (the device still locked
    /// after a restart) is not kept, so it does not count as "no key" until the app quits.
    var ownCache: [TokenKey: String?] = [:]
    /// A failed read is only remembered for two seconds: the view body asks on every redraw, and each ask
    /// would hit the keychain on the main thread again.
    var failedReadAt: [TokenKey: Date] = [:]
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
        if let why = keyLock(k, value) { say(why, error: true); return false }
        let old = ownToken(k)
        let ok = Keychain.set(k.rawValue, value)
        if ok { KeyHealth.saved(k.rawValue); KeyWritten.note(k.rawValue, strict: Keychain.strict) }
        // What the old key's host said about it does not hold for the new one.
        if ok, value != old {
            if k == .github {
                KeyHealth.forgetSSO()
                KeyHealth.forgetToken(host: "api.github.com")
                // The old token's reminder would warn about an end that no longer exists.
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [KeyReminder.id])
                UserDefaults.standard.removeObject(forKey: KeyReminder.key)
            } else if k == .vercel { KeyHealth.noteExpiry(host: "api.vercel.com", nil) }
        }
        let host = k == .github ? "GitHub" : k == .render ? "Render" : "Vercel"
        if ok, k != .vercelTeam, let e = AuditLog.keyChanged(platform: host, old: old, new: value, at: Date()) { AuditTrail.record(e) }
        // A limit belongs to the token that hit it: a new GitHub token is tried at once.
        if k == .github { RateGate.clear(); alertsByRepo = [:]; approvalsSeen = [:]; inbox = .init(); ApprovalCount.write(nil) }
        ownCache[k] = nil; failedReadAt[k] = nil
        return ok
    }
    /// MDM allowKeyEdit: why a key that is set up may not be replaced, or nil. A first key and deleting stay possible.
    func keyLock(_ k: TokenKey, _ value: String) -> String? {
        k == .vercelTeam ? nil : ManagedConfig.current.keyEditRefusal([(ownToken(k), value)])
    }
    /// The keychain may have changed while the app was away (or was locked): read it again.
    func forgetKeptTokens() { ownCache = [:]; failedReadAt = [:] }
    func linkedToken(_ k: TokenKey) -> String? {
        guard let l = linked, !ignoreLink, Self.linkRefusal == nil else { return nil }
        let v: String
        switch k { case .vercel: v = l.vercel; case .vercelTeam: v = l.vercelTeam; case .render: v = l.render; case .github: v = l.github }
        // A key reported as leaked stays unused, also when the Mac still delivers it.
        let leaked = UserDefaults.standard.stringArray(forKey: KeyPolicy.leakedKey) ?? []
        return v.isEmpty || (!leaked.isEmpty && KeyPolicy.isLeaked(k.rawValue, v, marks: leaked)) ? nil : v
    }
    /// "This key might be known": off this device, and the same key from the Mac is not used either.
    /// True when the Mac still delivers that very key.
    func dropLeakedKey(_ k: TokenKey) -> Bool {
        guard let leaked = token(k) else { return false }
        let fromMac = linkedToken(k).map(KeyPolicy.fingerprint) == KeyPolicy.fingerprint(leaked)
        let d = UserDefaults.standard
        d.set((d.stringArray(forKey: KeyPolicy.leakedKey) ?? []) + [KeyPolicy.leakedMark(k.rawValue, leaked)], forKey: KeyPolicy.leakedKey)
        setOwnToken(k, "")
        return fromMac
    }
    /// Why the MDM keeps the Mac's iCloud keys off this iPhone (allowMacLink, allowLinkedKeys), or nil.
    static var linkRefusal: String? { ManagedConfig.current.macKeysRefusal }
    /// The same for the keys in the code the Mac shows (allowQRLink, allowLinkedKeys).
    static var codeRefusal: String? { let m = ManagedConfig.current; return m.refusal(.linkQR) ?? m.refusal(.linkedKeys) }
    /// iCloud Keychain can take a minute after the Mac wrote: read again when the app comes back.
    /// Synced items can be slow to read, so never on the main thread.
    func refreshLink() async {
        // The MDM's allowMacLink = false reads nothing from the Mac; allowLinkedKeys = false takes no keys from it.
        let managed = ManagedConfig.current
        let found = managed.refusal(.linkMac) == nil ? await Task.detached { PhoneLink.readMacs() }.value : (macs: [], legacy: nil)
        let selected = UserDefaults.standard.string(forKey: Self.linkedMacKey)
        let mac = PhoneLink.choose(found.macs, selected: selected, legacy: found.legacy)
        // The first choice is kept, so two Macs do not take turns by who wrote last.
        if selected == nil, let id = mac?.id, !id.isEmpty { UserDefaults.standard.set(id, forKey: Self.linkedMacKey) }
        if found.macs != linkedMacs { linkedMacs = found.macs }
        if mac?.id != linkedMac { linkedMac = mac?.id }
        let l = mac?.keys
        let keys = managed.refusal(.linkedKeys) == nil ? l : nil
        if keys != linked { linked = keys }
        let id = mac?.id ?? ""
        let a = l == nil ? nil : await Task.detached { PhoneLink.readAutopilot(mac: id) }.value
        if a != autopilot { autopilot = a; writeMacState() }
        let f = l == nil ? nil : await Task.detached { PhoneLink.readFeed(mac: id) }.value
        // The widgets take freeze, today and on call from the feed: written again when it changed.
        if f != feed { feed = f; if loadedAt != nil { writeSnapshot() } }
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
        // The MDM's rules (QR codes, key changes, hosts and teams), before anything is written: a code with one refused
        // key is not taken at all.
        let managed = ManagedConfig.current
        var refused: [String] = []
        if let why = Self.codeRefusal { refused.append(why) }
        if let why = managed.keyEditRefusal([(ownToken(.vercel), k.vercel), (ownToken(.vercelTeam), given(k.vercel) ? k.vercelTeam : ""),
                                              (ownToken(.render), k.render), (ownToken(.github), k.github)]) { refused.append(why) }
        refused += SetupPolicy.refusals(saving: [("vercel", k.vercel), ("render", k.render), ("github", k.github)],
                                        vercelTeam: k.vercelTeam, managed: managed)
        if !refused.isEmpty { say(refused.joined(separator: "\n"), error: true); return false }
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

    /// The switch in Settings, or the MDM's requireAppLock (IDEEN-74 E383).
    static var lockOnOpen: Bool { UserDefaults.standard.bool(forKey: "lockOnOpen") || managedFlag("requireAppLock") }
    /// "Biometrics only" in Settings, or the MDM's biometricsOnly.
    static var biometricsOnly: Bool { UserDefaults.standard.bool(forKey: "biometricsOnly") || managedFlag("biometricsOnly") }
    /// A yes/no the MDM set, read straight from the managed dictionary (cheap enough to ask per view update).
    static func managedFlag(_ k: String) -> Bool { (UserDefaults.standard.dictionary(forKey: ManagedConfig.defaultsKey)?[k] as? Bool) == true }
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
        if Self.biometricsOnly, LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) {
            policy = .deviceOwnerAuthenticationWithBiometrics
        }
        let reason = L("Unlock Deploy Center", "Deploy Center entsperren")
        let ctx = LAContext()
        if policy == .deviceOwnerAuthenticationWithBiometrics { ctx.localizedFallbackTitle = "" }
        guard ctx.canEvaluatePolicy(policy, error: nil) else { locked = false; return }
        do {
            if try await ctx.evaluatePolicy(policy, localizedReason: reason) { locked = false; askOnLock = true }
        } catch let e as LAError where e.code == .biometryLockout && policy == .deviceOwnerAuthenticationWithBiometrics {
            if (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true { locked = false; askOnLock = true }
        } catch {}
    }
    var unlocking = false
    /// Only on going to the background: the Face ID sheet itself makes the app inactive.
    func lockIfWanted() {
        askOnLock = true    // away from the app: on return Face ID asks by itself again
        guard Self.lockOnOpen, !demo, !locked else { return }
        if LockGrace.minutes == 0 { locked = true } else if awaySince == nil { awaySince = Date() }
    }
    /// Since when the app is in the background with a grace period running.
    var awaySince: Date?
    /// The last touch on a window of the app; not published, a touch must not redraw anything (RootParts, TouchSeen).
    var lastTouch = Date()
    /// What PolicyCheck found at the last look (DeviceFacts.refresh): the banner over the list, and "block" rests deploys.
    @Published var policyViolations: [PolicyCheck.Violation] = []
    /// True once that period is over: the cover stays up until `lockIfAway` has locked.
    var graceExpired: Bool { awaySince.map { LockGrace.expired(since: $0, now: Date(), minutes: LockGrace.minutes) } ?? false }
    /// Back in the foreground: locks when the app was away longer than the grace period.
    func lockIfAway() {
        if graceExpired && Self.lockOnOpen && !demo { locked = true }
        awaySince = nil
        biometryCache = nil
    }

    /// "Face ID", "Touch ID", "Optic ID" or the device code, for texts that name it.
    var unlockName: String {
        let b = biometry
        return (b.enrolled ? b.name : nil) ?? L("the device code", "dem Gerätecode")
    }

    /// "Face ID" when the device has it and nothing is enrolled: confirmations then ask for the code.
    var biometryNotSetUp: String? { biometry.enrolled ? nil : biometry.name }

    /// Asked once, not on every redraw; `lockIfAway` empties it, because Face ID can be set up in Settings meanwhile.
    private var biometry: (name: String?, enrolled: Bool) {
        if let c = biometryCache { return c }
        let ctx = LAContext()
        var error: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)   // sets biometryType
        let name: String? = switch ctx.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: nil
        }
        let c = (name: name, enrolled: (error as? LAError)?.code != .biometryNotEnrolled)
        biometryCache = c
        return c
    }
    private var biometryCache: (name: String?, enrolled: Bool)?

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
    func wipeTraces() {
        teamCache = nil
        ETags.shared.removeAll()
        HistoryCache.clear(); LogCache.clear(); RenderDeps.shared.removeAll(); RateGate.clear(); NetLog.shared.removeAll(); RemoteOutbox.shared.clearLog(); CrashLog.clear()
        projects = []; errors = []; stale = []; loadedAt = nil; keyRefused = false; alertsByRepo = [:]; approvalsSeen = [:]; inbox = .init(); ApprovalCount.write(nil)
        wipeSerial += 1
        try? FileManager.default.removeItem(at: Background.lastURL)
        if let url = DeploySnapshot.groupURL { try? FileManager.default.removeItem(at: url) }
        let d = UserDefaults.standard
        for k in [Background.providerTimesKey, Background.lastRunKey, RateGate.key, FollowedRuns.defaultsKey, "widgetReloadAt", Notes.mutedKey, "usedQRCodes", NoteChoice.mutedKey, Snooze.defaultsKey, Pins.defaultsKey, ProjectNotes.defaultsKey, SinceVisit.defaultsKey, QueueAlarm.notedKey, RefreshPlan.changedKey, FocusNotes.key, NoteInbox.defaultsKey, StaleWaiting.notedKey, CauseMemo.key, FailureReminder.notedKey, FeedNotes.notedKey, IncidentStore.key, IncidentStore.remindedKey, OnCallMode.untilKey, Tenants.labelsKey, Tenants.sensitiveKey,
                  EnvNameCache.key, Self.approvalsOnlyMineKey, Self.approvalsMyClientsKey, WeeklyReport.profileHistoryKey, HealthTrend.defaultsKey, HealthCardRules.seenKey, KeyReminder.key] { d.removeObject(forKey: k) }
        WidgetCenter.shared.reloadAllTimelines()
        QuickActions.update([]); Spotlight.index([], demo: demo)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        LiveDeploy.endAll()
        MorningSummaryNote.cancel(); EveningSummaryNote.cancel()
        Task { await updateBadge() }
    }

    var waiting: [PhoneProject] { projects.waitingOnly }
    var waitingPRs: Int { projects.waitingPRCount }

    /// The project a note is about: a tap on the note opens it.
    private(set) var messageProject: String?
    func say(_ text: String, error: Bool = false, project: String? = nil, success: Bool = false, reload: Bool = false) {
        // An error stays until it is closed: a later, harmless note waits behind it instead of replacing it.
        if !error, messageIsError, message != nil { queued = (text, project, success, Date()); return }
        messageProject = project
        messageOffersReload = reload
        messageRetryKey = nil
        messageIsSuccess = success && !error
        message = text; messageIsError = error; messageSerial += 1    // the toast shows it and VoiceOver hears it there
    }
    func fail(_ text: String) { say(text, error: true) }
    /// Closes the note and forgets its project, so the next note does not lead to an old one (IDEEN-74 ui 1616).
    func clearMessage() { messageProject = nil; message = nil }
    /// Closes the note only when it is about this project (or about none): another project's error stays (IDEEN-74 ui 1657).
    func clearMessage(about key: String) { if messageProject == nil || messageProject == key { clearMessage() } }

    // MARK: Loading

    /// A reload asked for while one runs is not dropped: it runs once more right after.
    var reloadAgain = false

    /// Returns once a load that started after the call has finished (also when one was already running).
    /// False when it was cut off (the background refresh ran out of time): then nothing was replaced.
    @discardableResult
    func reload(inBackground: Bool = false) async -> Bool {
        // A person waiting for the list (not the background run) wants the foreground timeouts, also when a background
        // run started the load; a background run that joins a foreground load gets its own, shorter pass afterwards.
        // "Strict protection": the keys are for the unlocked, open app only, so nothing is read in the background.
        if inBackground && Keychain.strict { return false }
        // A list loaded again reads the team files again too: a changed one is seen without a restart.
        if !inBackground { wantsForeground = true; TeamLinkCache.files = [:] }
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
            NetLog.shared.beginRefresh()   // the calls of this pass count together (IDEEN-74 I739)
            lastLoadComplete = await HTTP.$inBackground.withValue(background) { await load() }
        } while reloadAgain && !Task.isCancelled
        loading = false
        await MorningSummaryNote.schedule(projects, demo: demo)
        await EveningSummaryNote.schedule(projects, demo: demo)
        await FreezeNote.schedule(feed, demo: demo)
        if !inBackground { followForeignBuilds() }
        return lastLoadComplete
    }
    var lastLoadComplete = false
    var wantsForeground = false

    /// Pull to refresh: offline there is nothing to read, and the spinner must not just vanish.
    func refreshByHand() async {
        if offline && !demo {
            let when = loadedAt.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)) }
            say(when.map { L("Offline. Showing the state of \($0).", "Offline. Stand von \($0).") } ?? L("Offline.", "Offline."))
            return
        }
        let began = Date()
        await reload()
        // A pull that took long says whose fault it was.
        if let slow = NetLog.slowest(NetLog.shared.calls, since: began) {
            say(L("\(slow.name) was slow: \(slow.seconds) s", "\(slow.name) war langsam: \(slow.seconds) s"))
        }
    }
    /// Rows of a provider that cannot be read are shown for a day at most.
    static let rowsExpire: TimeInterval = 24 * 3600

    /// The resolved Vercel team, per token: asked once, not on every status poll.
    var teamCache: (token: String, team: String?, teams: Int)?
    /// The Vercel teams and Render workspaces the keys reach, read only when the MDM lists allowed ones (DC-P011).
    var reachedTeams: [String] = [], reachedOwners: [String] = []
    func vercelTeam(_ v: String) async throws -> (id: String?, teams: Int) {
        if let t = vercelTeamToken() { return (t, 1) }
        if let c = teamCache, c.token == v { return (c.team, c.teams) }
        let r = try await Vercel.resolveTeam(token: v)
        teamCache = (v, r.id, r.teams)
        return r
    }

    /// What one provider answered: its rows and notes, or the error. Read concurrently in `load`.
    struct ProviderLoad {
        let provider: ProviderKind
        var list: [PhoneProject] = []
        var notes: [String] = []
        var teamNote: String? = nil
        var error: Error? = nil
        var reached: [String] = []
    }

    func loadVercel(_ v: String?) async -> ProviderLoad? {
        guard let v else { return nil }
        var out = ProviderLoad(provider: .vercel)
        do {
            teamCache = nil   // a new load may follow a new team; the polls in between reuse it
            let team = try await vercelTeam(v)
            let m = ManagedConfig.current
            if m.vercelTeamIds != nil { out.reached = ((try? await Vercel.teamDetails(token: v)) ?? []).map(\.id) }
            // vercelTeamIds: another team, or the personal account, is not read at all (docs/MDM.md).
            if !m.vercelTeamReadable(team.id) {
                out.teamNote = L("Vercel: your organization allows only listed teams. Enter one of their ids in Settings.",
                                 "Vercel: Deine Organisation erlaubt nur gelistete Teams. Trage eine ihrer IDs in den Einstellungen ein.")
                return out
            }
            if team.id == nil && team.teams > 1 {
                out.teamNote = L("Vercel: \(team.teams) teams, so only the personal account is shown. Enter a team id in Settings.",
                                 "Vercel: \(team.teams) Teams, darum nur das persönliche Konto. Team-ID in den Einstellungen eintragen.")
            }
            let r = try await Vercel(token: v, team: team.id).projects()
            out.list = r.list; out.notes = r.notes
        } catch { out.error = error }
        return out
    }

    func loadRender(_ r: String?) async -> ProviderLoad? {
        guard let r else { return nil }
        var out = ProviderLoad(provider: .render)
        do {
            let x = try await Render(key: r).projects()
            let m = ManagedConfig.current
            out.reached = Set(x.list.compactMap(\.owner)).sorted()
            out.list = x.list.filter { m.ownerAllowed($0.owner ?? "") }; out.notes = x.notes
        } catch { out.error = error }
        return out
    }

    /// How many made-up projects the demo shows: the six, or in a debug build what `-demoProjects` says.
    private static var demoCount: Int {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoProjects"), i + 1 < args.count else { return 0 }
        return min(1000, Int(args[i + 1]) ?? 0)
        #else
        return 0
        #endif
    }

    func load() async -> Bool {
        await refreshLink()
        if demo {
            projects = DemoData.projects(count: Self.demoCount); loadedAt = Date(); errors = []; stale = []; keyRefused = false
            Background.providerTimes = [:]; writeSnapshot(); return true
        }
        // Offline: keep what is there; the list says so, and the path monitor reloads when it is back.
        if offline { return false }
        let previous = projects.isEmpty ? (Background.readLast() ?? []) : projects
        var all: [PhoneProject] = [], errs: [String] = [], failed: Set<ProviderKind> = [], refused = false, refusedHosts: [String] = []
        var configured: Set<String> = [], read: Set<ProviderKind> = []
        func note(_ provider: ProviderKind, _ error: Error) {
            if (error as? APIError)?.isAuth == true { refused = true; refusedHosts.append(provider.rawValue) }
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
            if l.provider == .vercel { reachedTeams = l.reached } else { reachedOwners = l.reached }
            all += l.list; errs += l.notes.map { l.provider.rawValue + ": " + $0 }
        }
        // iOS ended the background time: keep what was there, write nothing half-done.
        if Task.isCancelled { return false }
        let managed = ManagedConfig.current
        if managed.providerAllowed("github") { await fillFromGitHub(&all) }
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
        noteAutoDeployBackOn(old: previous, new: all.filter(managed.lists))
        projects = Self.sorted(all.filter(managed.lists))    // also the rows kept from before a rule changed
        errors = errs; stale = failed; keyRefused = refused; refusedBy = refusedHosts
        loadedAt = times.values.min() ?? now
        if ManagedConfig.current.vercelTeamIds != nil || ManagedConfig.current.renderOwnerIds != nil { DeviceFacts.refresh(self) }
        writeSnapshot()
        // What the person has seen; the background refresh only notes what is new after this.
        Background.writeLast(projects)
        await updateBadge()
        return true
    }

    /// One GitHub read per repo and branch, then one per other live commit of it (the open PRs are
    /// the repo's, so they are read once). At most four at a time.
    func fillFromGitHub(_ all: inout [PhoneProject]) async {
        let gh = GitHub(token: token(.github))
        // A repo outside the MDM's githubOrgs is not asked about at all, not only hidden (IDEEN-74 enterprise 656).
        func rb(_ p: PhoneProject) -> String? { guard let r = p.repo, let b = p.branch, ManagedConfig.current.repoAllowed(r) else { return nil }; return r + "@" + b }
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
        // A refused right says where to look for the missing scope.
        if let e = error as? APIError, e.status == 403, !e.rateLimited {
            return explain(error) + " " + ScopeHint.text(provider: provider.rawValue, message: e.message)
        }
        return explain(error)
    }

    // MARK: Deploy, cancel and rollback (Face ID first)

    /// Before Face ID: with no network the request would wait for one, and could start the build much later.
    /// `missed`: the projects a deploy was meant for; they are named in the hint when the network is back.
    func requireOnline(missed: [String] = []) -> Bool {
        guard offline else { return true }
        missedOffline = OfflineMissed.add(missedOffline, missed)
        fail(L("You are offline. Nothing was started.", "Du bist offline. Es wurde nichts gestartet."))
        return false
    }

    /// True while a Face ID question of a deploy is open: the app is inactive then, but nothing needs covering.
    @Published var authenticating = false

    /// The last refusal of the deploy gate per project key (PhoneStoreGate.swift): the deploy question shows its lock.
    @Published var gateLocks: [String: DeployGate.Outcome] = [:]
    /// When the gate last checked a project, and who had approved: said in the deploy question.
    @Published var gateChecks: [String: GateCheck] = [:]

    var lockout = AuthLockout()

    func authenticate(_ reason: String) async -> Bool {
        authCanceled = false
        if let s = lockout.remaining() {
            say(L("Too many tries. Deploying is paused for \(s) s.", "Zu viele Versuche. Deployen ist noch \(s) s pausiert."), error: true)
            return false
        }
        authenticating = true
        defer { authenticating = false }
        let ctx = LAContext()
        var err: NSError?
        // Face ID or Touch ID, with the passcode as a fallback; "Biometrics only" in Settings drops the
        // fallback (someone who watched the passcode could otherwise deploy to production).
        var policy: LAPolicy = Self.biometricsOnly ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        // No Face ID set up (or locked out): "biometrics only" cannot be met, so the passcode stays the way in
        // instead of a message about a passcode that exists.
        if policy == .deviceOwnerAuthenticationWithBiometrics, !ctx.canEvaluatePolicy(policy, error: nil) { policy = .deviceOwnerAuthentication }
        // "Biometrics only" offers no passcode button after a failed scan.
        if policy == .deviceOwnerAuthenticationWithBiometrics { ctx.localizedFallbackTitle = "" }
        guard ctx.canEvaluatePolicy(policy, error: &err) else {
            fail(L("Set a passcode on this device to deploy from it.", "Lege einen Code für dieses Gerät fest, um von hier zu deployen."))
            return false
        }
        do {
            let ok = try await ctx.evaluatePolicy(policy, localizedReason: reason)
            guard ok else { return false }
            lockout.succeeded()
            // A new face or finger since the last deploy: stop once and say so (IDEEN-74 F437). Only a hash is kept.
            let d = UserDefaults.standard, now = BiometryState.fingerprint(ctx.evaluatedPolicyDomainState)
            let verdict = BiometryState.compare(stored: d.string(forKey: BiometryState.key), current: now)
            if let now { d.set(now, forKey: BiometryState.key) }
            if let t = BiometryState.text(verdict) { say(t, error: true); return false }
            return true
        }
        catch let e as LAError {
            switch e.code {
            case .userCancel, .systemCancel, .appCancel, .userFallback:
                say(L("Canceled. Nothing was started.", "Abgebrochen. Es wurde nichts gestartet."))
                authCanceled = !messageIsError    // behind a standing error the note waits: no button on that one
            case .biometryLockout:
                say(L("Face ID is locked after too many tries. Unlock the device with its code, then try again.",
                      "Face ID ist nach zu vielen Versuchen gesperrt. Entsperre das Gerät mit dem Code und versuch es dann noch einmal."), error: true)
            case .authenticationFailed:
                lockout.failed()
                say(L("Not recognized. Nothing was started.", "Nicht erkannt. Es wurde nichts gestartet."), error: true)
            default: say(e.localizedDescription, error: true)
            }
            return false
        } catch { say(error.localizedDescription, error: true); return false }
    }

    /// The "Deploy with Face ID" action of a note: the list is read again first (a cold start shows the list of
    /// the last run, and a deploy pins the newest commit), then the usual confirmation opens (unless a rule
    /// refuses the deploy); Face ID follows it.
    func deployFromNote(key: String, madeFor sha: String? = nil) async {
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
        // A note for one commit never leads to deploying another: then the project only opens.
        if let sha, TeamDaily.action(madeFor: sha, headNow: p.headSha) == .openOnly {
            say(L("\(p.shownName) waits on another commit than the one asked for. Nothing was started.",
                  "\(p.shownName) wartet auf einen anderen Commit als den angefragten. Es wurde nichts gestartet."))
            return
        }
        // The same checks as the deploy itself, before the question opens: a refusal says why instead.
        guard !refusedByRole(.deploy, p) else { return }
        if !demo {
            guard requireOnline(missed: [p.shownName]) else { return }
            guard await passGate(p, .deploy, sha: p.foreignRepo ? nil : p.headSha) != nil else { return }
        }
        confirmDeployKey = key
    }

    /// The role of this iPhone and the MDM's limits (Roles.swift, ideas 74 B): a refused action says why and starts
    /// nothing. Asked before Face ID, so nobody confirms what will not happen. ios/Tests/check-role-gates.py checks every write asks it.
    func refusedByRole(_ a: Roles.Action, _ p: PhoneProject? = nil, bulk: Int? = nil) -> Bool {
        if let why = Roles.refusal(a, Roles.current(), managed: .current, project: p?.name, bulk: bulk) { say(why, error: true); return true }
        // A violation of the MDM's rules with severity "block" (PolicyCheck, IDEEN-74 E407) rests what changes a host.
        if !demo, [.deploy, .rollback, .bulkDeploy, .redeploy, .promote].contains(a) {
            // allowedProviders, vercelTeamIds, renderOwnerIds: what is not listed is not touched either.
            if let p, !ManagedConfig.current.lists(p) {
                say(L("Your company does not allow this host or team on this iPhone. Nothing was started.",
                      "Deine Firma erlaubt diesen Anbieter oder dieses Team auf diesem iPhone nicht. Es wurde nichts gestartet."), error: true)
                return true
            }
            if let b = PolicyCheck.banner(policyViolations.filter { $0.severity == .block }) { say(b.text, error: true); return true }
        }
        return false
    }

    /// Several at once with one Face ID question (IDEEN-12 C54); each still follows its own build.
    func deployMany(_ ps: [PhoneProject]) async {
        let todo = ps.filter { running[$0.key] == nil }
        guard !todo.isEmpty else { return }
        guard !refusedByRole(.bulkDeploy, bulk: todo.count) else { return }
        var gates: [String: DeployGate.Outcome] = [:]
        if !demo {
            guard requireOnline(missed: todo.map(\.shownName)) else { return }
            // Each project's team rules and approvals (deploy-center.json), before the one Face ID question. One refused:
            // none starts, so one tap never starts fewer projects than were confirmed.
            var refused: [String] = []
            for p in todo {
                if let o = await passGate(p, .bulk, sha: p.foreignRepo ? nil : p.headSha, count: todo.count, quiet: true) { gates[p.key] = o }
                else if let o = gateLocks[p.key] { refused.append(([p.shownName + ":"] + o.lines).joined(separator: "\n")) }
            }
            if !refused.isEmpty {
                say(([L("Nothing was started: \(plural(refused.count, ("project", "Projekt"), ("projects", "Projekte"))) may not be deployed now.",
                         "Es wurde nichts gestartet: \(plural(refused.count, ("project", "Projekt"), ("projects", "Projekte"))) dürfen gerade nicht deployt werden.")]
                     + refused).joined(separator: "\n"), error: true)
                return
            }
            guard await authenticate(L("Deploy \(plural(todo.count, ("project", "Projekt"), ("projects", "Projekte")))", "\(plural(todo.count, ("project", "Projekt"), ("projects", "Projekte"))) deployen")) else { return }
            // Many at once: a second question, so that one tap and one glance cannot start a whole fleet.
            if BatchGuard.needsSecondConfirm(count: todo.count) {
                guard await authenticate(L("Really deploy \(todo.count) projects?", "Wirklich \(todo.count) Projekte deployen?")) else { return }
            }
        }
        // One Live Activity for the batch; each project still follows its own build.
        if todo.count > 1 { bundle(Set(todo.map(\.key)), title: L("Deploy all", "Alle deployen")) }
        batchHaptic = false; defer { batchHaptic = nil }
        if todo.count > 1 { bulkStart = (Set(todo.map(\.key)), 0) }
        defer { bulkStart = nil }
        let gated = gates
        await withTaskGroup(of: Void.self) { g in
            for p in todo { g.addTask { await self.deploy(p, authenticated: true, gated: gated[p.key]) } }
        }
        // A deploy that never got as far as being followed counts as failed.
        for p in todo where batch?.result[p.key] == nil { batchEnded(p.key, ok: false) }
    }

    /// Several builds at once share one activity: iOS allows only a few.
    struct Batch {
        var keys: Set<String>; let live: LiveDeploy; var result: [String: Bool] = [:]
        var ok: Int { result.values.filter { $0 }.count }
        @MainActor var words: String { LiveDeploy.batchWords(live: ok, failed: result.count - ok, total: keys.count) }
    }
    var batch: Batch?
    /// The run of several that is going out now, and how many of its deploys are on their way.
    private var bulkStart: (keys: Set<String>, started: Int)?
    func startedNote(_ p: PhoneProject, demo: Bool) -> String {
        let demoMark = demo ? L(" (demo)", " (Demo)") : ""
        guard var b = bulkStart, b.keys.contains(p.key) else {
            return demo ? L("Deploy started (demo).", "Deploy gestartet (Demo).") : L("Deploy of \(p.shownName) started.", "Deploy von \(p.shownName) gestartet.")
        }
        b.started += 1
        bulkStart = b
        return ActivityWords.startedWords(b.started, of: b.keys.count) + demoMark + "."
    }
    /// The runs with an activity of their own.
    var solo: [String: LiveDeploy] = [:]

    /// Puts these runs, and every run that has its own activity, into the shared one (made here if there is none).
    func bundle(_ keys: Set<String>, title: String) {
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
    func activity(_ p: PhoneProject, rollback: Bool) -> LiveDeploy? {
        if batch != nil || solo.contains(where: { $0.key != p.key && $0.value.started }) {
            bundle([p.key], title: L("Several builds", "Mehrere Builds"))
            if batch?.keys.contains(p.key) == true { return nil }
        }
        let own = LiveDeploy.start(p, rollback: rollback)
        solo[p.key] = own
        return own
    }

    /// One run ended. The batch ends with its last one.
    func batchEnded(_ key: String, ok: Bool) {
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
    var autoFollowed: Set<String> = []
    func followForeignBuilds() {
        guard UserDefaults.standard.bool(forKey: LiveDeploy.autoKey), !demo, LiveDeploy.enabled,
              UIApplication.shared.applicationState != .background else { return }
        let resumed = Set(FollowedRuns.fresh().map(\.key))    // resumeFollowed takes those
        for p in projects where p.building && running[p.key] == nil && !resumed.contains(p.key) {
            guard let id = p.latestId, autoFollowed.insert(id).inserted else { continue }
            Task { await followBuild(p) }
        }
    }

    func movedOn(_ p: PhoneProject, askAgain: Bool) -> Bool {
        guard let head = projects.first(where: { $0.key == p.key })?.headSha, head != p.headSha else { return false }
        say(L("\(p.shownName) has a newer commit now. Nothing was started; check and deploy again.",
              "\(p.shownName) hat jetzt einen neueren Commit. Es wurde nichts gestartet; prüfe und deploye noch einmal."), error: true, project: p.key)
        // After the old question has closed: a closing sheet would swallow the new one.
        if askAgain { Task { try? await Task.sleep(for: .milliseconds(500)); confirmDeployKey = p.key } }
        return true
    }
    func deployClient(_ p: PhoneProject) async throws -> any DeployClient {
        switch p.provider {
        case .vercel: return try await vercel()
        case .render: return Render(key: token(.render) ?? "")
        }
    }

    func offerRetry(_ p: PhoneProject) {
        guard authCanceled else { return }
        authCanceled = false
        messageRetryKey = p.key
    }
    func deployConfirmed(_ p: PhoneProject) {
        // "Deploy all" vibrates once for the batch, not once per project.
        if batchHaptic != true { Haptics.play(.deploy); if batchHaptic == false { batchHaptic = true } }
        // Only a confirmed deploy teaches Siri a habit; a question that was cancelled does not.
        Donations.prepared(p)
    }

    func rollbackConfirmed(_ p: PhoneProject, to target: RollbackTarget) {
        Haptics.play(.rollback)
    }

    func followRun(_ p: PhoneProject, _ id: String, rollback: Bool, sha: String?) async {
        await follow(p, id, rollback: rollback, sha: sha)
    }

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

    /// The build this app follows, else the newest attempt the list shows.
    func buildId(_ p: PhoneProject) -> String? { deployIds[p.key] ?? (p.building ? p.latestId : nil) }

    /// Keys of followed deploys the person canceled in the app: their "canceled" end is not a failure.
    var userCanceled: Set<String> = []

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
        guard !refusedByRole(.cancel, p) else { return }
        if demo { say(L("Build of \(p.shownName) canceled (demo).", "Build von \(p.shownName) abgebrochen (Demo).")); return }
        guard requireOnline() else { return }
        // Policy: a cancel only stops something, so only the device, the role and observers can hold it back (no request).
        guard await passGate(p, .cancel, sha: nil) != nil else { return }
        guard await authenticate(L("Cancel the build of \(p.shownName)", "Build von \(p.shownName) abbrechen")) else { return }
        guard !refusedByRole(.cancel, p) else { return }
        // Marked before the cancel goes out: the followed deploy may see "canceled" before this call returns.
        let followed = running[p.key] != nil
        if followed { userCanceled.insert(p.key) }
        do {
            switch p.provider {
            case .vercel: try await vercel().cancel(id)
            case .render: try await Render(key: token(.render) ?? "").cancel(p, id)
            }
            AuditTrail.record(.init(at: Date(), event: .cancelled, platform: p.provider.rawValue, name: p.shownName,
                                    detail: "Build \(id) canceled from the iPhone", by: auditLogin ?? ""))
            say(L("Build of \(p.shownName) canceled.", "Build von \(p.shownName) abgebrochen."), success: true)    // spoken by the toast, felt as success
            if !followed { await reload() }    // a followed deploy ends its loop itself ("canceled" by this mark, not a failure)
        } catch {
            if let lost = cancelLostText(error, p.shownName) {
                // The mark stays: a "canceled" end of the followed build is then not reported as a failure.
                say(lost, error: true)
                if !followed { await reload() }
            } else { userCanceled.remove(p.key); say(describe(error, p.provider), error: true) }
        }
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

    /// A rollback without a deploy of its own to watch: done when the target is what is live, at most 5 minutes.
    /// Vercel moves the domain to the old deploy; Render without an id builds the old commit anew.
    func followTarget(_ p: PhoneProject, _ target: String, sha: String?, since: Date? = nil) async {
        await follow(p, target, since: since, rollback: true, limit: 5 * 60, byTarget: true, sha: sha) {
            switch p.provider {
            case .vercel: return try await self.vercel().productionId(p) == target ? "ready" : "rollback"
            case .render:
                guard let sha else { return "unknown" }
                return try await Render(key: self.token(.render) ?? "").liveCommit(p) == sha ? "live" : "rollback"
            }
        }
    }

    /// Vercel Rolling Release: approves the next stage. More visitors get the new deploy, so it counts as a promote for
    /// the role and as a deploy of that commit for the team rules and approvals, then Face ID.
    func advanceRolling(_ p: PhoneProject, _ seen: Vercel.RollingRelease) async {
        guard p.provider == .vercel, running[p.key] == nil, !demo,
              let canary = seen.canaryId, let stage = seen.nextStage else { return }
        guard !refusedByRole(.promote, p) else { return }
        running[p.key] = "service"; defer { running[p.key] = nil }
        guard requireOnline() else { return }
        do {
            let v = try await vercel()
            let c = try await v.commit(of: canary)
            // Approvals belong to a commit: without one the rules would be asked about the branch head instead.
            if !p.foreignRepo && c.sha == nil {
                say(L("Vercel names no commit for this rollout, so the team rules cannot be checked. Advance it in the Vercel dashboard.",
                      "Vercel nennt für diesen Rollout keinen Commit, die Teamregeln lassen sich nicht prüfen. Schalte ihn im Vercel-Dashboard weiter."), error: true)
                return
            }
            guard await passGate(p, .deploy, sha: p.foreignRepo ? nil : c.sha, message: c.message) != nil else { return }
            guard await authenticate(L("Advance the rollout of \(p.shownName)", "Rollout von \(p.shownName) weiterschalten")) else { return }
            guard await waitOutUndo(p) else { return }
            // Read again: someone else may have moved or ended it while the question was open.
            guard let now = try await v.rollingRelease(p), now.sameStep(as: seen) else {
                say(L("The rollout changed meanwhile. Nothing was done.", "Der Rollout hat sich inzwischen geändert. Es wurde nichts getan."), error: true)
                return
            }
            guard !refusedByRole(.promote, p) else { return }
            Haptics.play(.deploy)
            try await v.advanceRolling(p, canary: canary, to: stage)
            say(L("\(p.shownName): the rollout moves to the next stage.", "\(p.shownName): Der Rollout geht zur nächsten Stufe."), project: p.key, success: true)
        } catch { say(describe(error, p.provider), error: true) }
    }

    /// Vercel Rolling Release: aborts it. Vercel has no abort call; a rollback to the deploy the other visitors still get
    /// ends the rollout, so role, team rules and Face ID are those of a rollback.
    func abortRolling(_ p: PhoneProject, _ seen: Vercel.RollingRelease) async {
        guard p.provider == .vercel, running[p.key] == nil, !demo, let live = seen.liveId else { return }
        guard !refusedByRole(.rollback, p) else { return }
        running[p.key] = "rollback"; defer { running[p.key] = nil }
        guard requireOnline() else { return }
        do {
            let v = try await vercel()
            let c = try await v.commit(of: live)
            guard await passGate(p, .rollback, sha: c.sha, message: c.message) != nil else { return }
            guard await authenticate(L("Abort the rollout of \(p.shownName)", "Rollout von \(p.shownName) abbrechen")) else { return }
            guard await waitOutUndo(p) else { return }
            guard let now = try await v.rollingRelease(p), now.canaryId == seen.canaryId, now.liveId == live else {
                say(L("The rollout changed meanwhile. Nothing was done.", "Der Rollout hat sich inzwischen geändert. Es wurde nichts getan."), error: true)
                return
            }
            guard !refusedByRole(.rollback, p) else { return }
            Haptics.play(.rollback)
            do { try await v.rollback(p, to: live) } catch let e where deployMayHaveStarted(e) {
                runUnclear(p, sha: c.sha, detail: "Rollout abort: the answer got lost")
                say(L("Unclear whether the rollback of \(p.shownName) started. Check its history first.",
                      "Unklar, ob der Rollback von \(p.shownName) gestartet ist. Prüfe zuerst den Verlauf."), error: true, project: p.key, reload: true)
                return
            } catch {
                rollbackFailed(p)
                throw error
            }
            rollbackSent(p, to: RollbackTarget(id: live, sha: c.sha), noted: L("Rollout aborted", "Rollout abgebrochen"))
            say(L("\(p.shownName): rollout aborted, all visitors go back to the deploy before.",
                  "\(p.shownName): Rollout abgebrochen, alle Besucher bekommen wieder den Deploy davor."), project: p.key, success: true)
        } catch { say(describe(error, p.provider), error: true) }
    }

    /// Render: pause, resume or restart, after Face ID.
    func serviceAction(_ p: PhoneProject, _ a: RenderAction) async {
        guard p.provider == .render, running[p.key] == nil else { return }
        guard !refusedByRole(.deploy, p) else { return }
        running[p.key] = "service"; defer { running[p.key] = nil }
        if demo { say("\(p.shownName): \(a.done) (demo)."); return }
        guard requireOnline() else { return }
        guard await passServiceGate(p) else { return }
        guard await authenticate(L("\(a.verb): \(p.shownName)", "\(a.verb): \(p.shownName)")) else { return }    // verb is translated
        guard !refusedByRole(.deploy, p) else { return }
        do {
            try await Render(key: token(.render) ?? "").service(p, a)
            say("\(p.shownName): \(a.done).", project: p.key, success: true)
            try? await Task.sleep(for: .seconds(2)); await reload()
        } catch { say(describe(error, p.provider), error: true) }
    }

    /// Render: auto-deploy off ("every push builds" is what costs build minutes) or back on, after Face ID.
    /// Vercel is not offered here: switching it off there disconnects Git, which the Mac app does and remembers the repo for.
    func setAutoDeploy(_ p: PhoneProject, on: Bool) async {
        guard p.provider == .render, running[p.key] == nil else { return }
        guard !refusedByRole(.deploy, p) else { return }
        running[p.key] = "service"; defer { running[p.key] = nil }
        let word = on ? L("on", "an") : L("off", "aus")
        if demo { say(L("\(p.shownName): auto-deploy \(word) (demo).", "\(p.shownName): Auto-Deploy \(word) (Demo).")); return }
        guard requireOnline() else { return }
        guard await passServiceGate(p) else { return }
        guard await authenticate(on ? L("Turn on auto-deploy: \(p.shownName)", "Auto-Deploy einschalten: \(p.shownName)")
                                    : L("Turn off auto-deploy: \(p.shownName)", "Auto-Deploy abschalten: \(p.shownName)")) else { return }
        guard !refusedByRole(.deploy, p) else { return }
        do {
            try await Render(key: token(.render) ?? "").setAutoDeploy(p, on: on)
            say(L("\(p.shownName): auto-deploy \(word).", "\(p.shownName): Auto-Deploy \(word)."))
            if let i = projects.firstIndex(where: { $0.key == p.key }) { projects[i].autoDeploy = on }    // our own change: no notice
            await reload()
        } catch { say(describe(error, p.provider), error: true) }
    }

}