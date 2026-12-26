// Deploy Center for iPhone and iPad — Entry point and the background refresh.

import BackgroundTasks
import SwiftUI
import UserNotifications

@main
struct DeployCenterApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(store: delegate.store).modifier(LogFromNote(store: delegate.store)).linkGate(delegate.store).modifier(DeviceWatch(store: delegate.store))
                // A deploy question handed over from another device: it opens here, a tap and Face ID still start it.
                // Said first, so the question does not come out of nowhere (IDEEN-74 ui 1577).
                .onContinueUserActivity(Spotlight.deployActivity) { a in
                    if let k = Spotlight.key(a) {
                        delegate.store.say(L("Handed over from the Mac", "Vom Mac übernommen"))
                        // Another commit waits by now: it only opens the project, as a tap on an old notification does.
                        let sha = a.userInfo?["sha"] as? String
                        Task { await delegate.store.deployFromNote(key: k, madeFor: sha) }
                    }
                }
                // Links and notifications use the window that is there instead of opening a new, empty one (IDEEN-74 ui 1574).
                .handlesExternalEvents(preferring: Set(["*"]), allowing: Set(["*"]))
        }
            .backgroundTask(.appRefresh(Background.id)) {
                await Background.run()
            }
            .onChange(of: phase) { _, p in
                if p == .background { Background.schedule(); delegate.store.cancelUndoOnLeave(); delegate.store.lockIfWanted() }
                if p == .active {
                    Donations.waiting()
                    let st = delegate.store
                    LiveDeploy.sweep(following: Set(st.running.keys), building: Set(st.projects.filter(\.building).map(\.key)))
                }
            }
            // iPad with a keyboard: ⌘R reads everything again, ⌘D deploys the selected project, ⌘, opens Settings;
            // ⌘1–6 filter, ⌘[ goes back, ⇧⌘P pins (Shortcuts.swift).
            .commands { DeployCommands(); ListCommands() }
    }
}

/// Owns the store, so a tapped notification can open its project; shows notifications in the foreground too.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let store = PhoneStore.shared

    /// For the scene delegate (home-screen quick actions): the one app delegate.
    static weak var current: AppDelegate?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Self.current = self
        StartTimer.begin()
        CrashReports.shared.start()
        UNUserNotificationCenter.current().delegate = self
        Notes.registerActions()
        LiveDeploy.endOrphans()
        // The company can turn on IP masking for shared logs (MDM maskIPs), never off (IDEEN-74 J759).
        if ManagedConfig.current.maskIPs == true { LogMask.maskIPs = true }
        // What is older than its retention period goes at each start (IDEEN-74 J726): the history cache by the choice in
        // Settings (7/30/90 days) or the company's period.
        HistoryCache.prune(days: Retention.days(.history, chosen: UserDefaults.standard.object(forKey: Retention.historyDaysKey) as? Int,
                                                managed: ManagedConfig.current.retentionDays))
        // "Cancel" on the Live Activity: the same path as the app's button, with its Face ID question.
        CancelBuildIntent.handler = { key in await PhoneStore.shared.cancelFromActivity(key) }
        DismissActivityIntent.handler = { LiveDeploy.end(activityID: $0) }
        OpenLogIntent.handler = { PhoneStore.shared.logKey = $0 }
        ReloadListIntent.handler = { await Background.run() }
        // Notes that cannot come in the background: said once at the start, not only deep in Settings.
        if UserDefaults.standard.bool(forKey: "notify"),
           let cause = SettingsLogic.backgroundCause(refreshAvailable: application.backgroundRefreshStatus == .available,
                                                     lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) {
            store.say(SettingsLogic.backgroundText(cause))
        }
        return true
    }

    /// Strict key protection on: no keyboard from another app, which could read a key as it is typed (IDEEN-74 F446).
    func application(_ application: UIApplication, shouldAllowExtensionPointIdentifier id: UIApplication.ExtensionPointIdentifier) -> Bool {
        id != .keyboard || !Keychain.strict
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        // Started by a quick action: handled once the store exists (it does: it is made with this delegate).
        if let item = options.shortcutItem { QuickActions.handle(item, store: store) }
        return c
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let id = notification.request.identifier
        // The end of an own deploy: the toast says the same, no banner and no sound on top (IDEEN-74 ui 1580).
        // Behind the lock no banner with a name over the cover either (IDEEN-74 ui 1597).
        let locked = await MainActor.run { store.locked }
        let quiet = locked || id.hasPrefix("deploy-") || id.hasPrefix("failed:")
        return quiet ? [.list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let key = response.notification.request.content.userInfo["project"] as? String
        let sha = response.notification.request.content.userInfo["sha"] as? String
        let id = response.notification.request.identifier
        // Seen: the history's unread count agrees with what was read (IDEEN-74 ui 1581).
        await MainActor.run { var box = NoteInbox.load(); box.markRead(noteIdentifier: id, project: key); box.save() }
        if response.actionIdentifier == Notes.seenAction { return }   // marked as read above
        if response.actionIdentifier == Notes.settingsAction {await MainActor.run { store.openPage = AppPage.keys }; return }
        if response.actionIdentifier == Notes.muteAction { Notes.muteToday(); return }
        if response.actionIdentifier == Notes.muteHourAction { Notes.muteHour(); return }
        if response.actionIdentifier == Notes.muteProjectAction { if let key { Notes.muteProject(key) }; return }
        if response.actionIdentifier == Notes.logAction, let key {
            await MainActor.run { store.logKey = key }
            return
        }
        // The project's own https page; without one (or before the list is read) the project opens instead.
        if response.actionIdentifier == Notes.siteAction, let key {
            await MainActor.run {
                if let d = store.projects.first(where: { $0.key == key })?.domain,
                   let u = URL(string: d.contains("://") ? d : "https://" + d), case .open = SafeLink.verdict(u, known: [d]) {
                    UIApplication.shared.open(u)
                } else { store.openKey = key }
            }
            return
        }
        // Only opens the rollback question; its button and Face ID start it.
        if response.actionIdentifier == Notes.rollbackAction, let key {
            await MainActor.run { store.rollbackKey = key }
            return
        }
        if response.actionIdentifier == Notes.deployAction, let key {
            await MainActor.run { Task { await store.deployFromNote(key: key, madeFor: sha) } }
            return
        }
        // A note about no project leads where it goes on: the key settings, the insights or the history (IDEEN-74 ui 1583).
        await MainActor.run {
            if let key { store.openKey = key }
            else if [UNNotificationDefaultActionIdentifier, Notes.openAction].contains(response.actionIdentifier) { store.openPage = AppPage.forNote(id) }
        }
    }
}

/// Only for quick actions on the app icon while the app runs; SwiftUI keeps the window.
@MainActor
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        guard let store = AppDelegate.current?.store else { completionHandler(false); return }
        completionHandler(QuickActions.handle(item, store: store))
    }
}

/// Quick actions on the app icon: "Refresh", and the projects that need a look (failed first, then waiting).
@MainActor
enum QuickActions {
    static let reload = "app.deploycenter.ios.reload", open = "app.deploycenter.ios.open"
    static let recent = "app.deploycenter.ios.recent", search = "app.deploycenter.ios.search", failedOnes = "app.deploycenter.ios.failed", waitingOnes = "app.deploycenter.ios.waiting"

    static func update(_ projects: [PhoneProject]) {
        // Names on the home screen are visible without the app lock: not with "Lock when opened" or "Keep out of Spotlight".
        let hide = PhoneStore.hideNames || Spotlight.keptOut
        // Hidden until later on this iPhone: not "needs a look" here either (IDEEN-74 ui 1596).
        let snoozed = Snooze.active()
        let needLook = projects.filter { $0.group != .live && snoozed[$0.key] == nil }
        let look = hide ? [] : Array(needLook.prefix(3))
        var items: [UIApplicationShortcutItem] = look.map { p in
            // Two projects of one name: the host tells them apart (IDEEN-74 ui 1586).
            let twin = projects.filter { $0.name == p.name }.count > 1
            return UIApplicationShortcutItem(type: Self.open, localizedTitle: p.shownName,
                                             localizedSubtitle: twin ? p.stateText + " · " + p.provider.rawValue : p.stateText,
                                             icon: UIApplicationShortcutIcon(systemImageName: p.building ? "hammer" : p.failed ? "exclamationmark.triangle" : "clock"),
                                             userInfo: ["project": p.key as NSString])
        }
        // Names hidden: the counts without a name, opening the list filtered (IDEEN-74 ui 1585).
        if hide, let line = QuickWords.counts(waiting: needLook.waitingOnly.count, failed: needLook.filter(\.failed).count) {
            // The filter is in the type: nothing but a project key goes into an item's userInfo.
            items.append(UIApplicationShortcutItem(type: needLook.contains(where: \.failed) ? Self.failedOnes : Self.waitingOnes, localizedTitle: line,
                                                   localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "line.3.horizontal.decrease.circle"),
                                                   userInfo: nil))
        }
        // Free places get the timeline and the search: a long press on the icon is never almost empty (IDEEN-74 ui 1584).
        if items.count < 3 {
            items.append(UIApplicationShortcutItem(type: Self.recent, localizedTitle: L("Recent deploys", "Letzte Deploys"), localizedSubtitle: nil,
                                                   icon: UIApplicationShortcutIcon(systemImageName: "clock.arrow.circlepath"), userInfo: nil))
        }
        if items.count < 3 {
            items.append(UIApplicationShortcutItem(type: Self.search, localizedTitle: L("Search", "Suchen"), localizedSubtitle: nil,
                                                   icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass"), userInfo: nil))
        }
        UIApplication.shared.shortcutItems = items + [UIApplicationShortcutItem(type: Self.reload, localizedTitle: L("Reload", "Neu laden"), localizedSubtitle: nil,
                                                                                icon: UIApplicationShortcutIcon(systemImageName: "arrow.clockwise"), userInfo: nil)]
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem, store: PhoneStore) -> Bool {
        switch item.type {
        case reload:
            // With the app open, the tap shows its effect (IDEEN-74 ui 1595).
            if UIApplication.shared.applicationState == .active { store.say(L("Reloading …", "Wird neu geladen …")) }
            Task { await store.reload() }; return true
        case open:
            guard let key = item.userInfo?["project"] as? String else { return false }
            store.openKey = key; return true
        case recent: store.openPage = AppPage.recent; return true
        case search: store.searchRequest = ""; return true
        case failedOnes: store.searchRequest = "is:failed"; return true
        case waitingOnes: store.searchRequest = "is:waiting"; return true
        default: return false
        }
    }
}

enum Background {
    static let id = "app.deploycenter.ios.refresh"
    /// Why the last request for a background refresh failed, for Settings. Nil when it worked.
    @MainActor static var scheduleError: String?

    /// Asked at launch, when the app goes to the background and when Settings change: iOS keeps one.
    @MainActor static func schedule() {
        // Strict protection: there is no background check, so none is asked for and a pending one is dropped.
        guard Keychain.mayRead(inBackground: true) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
            scheduleError = nil
            return
        }
        let r = BGAppRefreshTaskRequest(identifier: id)
        // Sooner while a build runs, later at night and when nothing changed for hours.
        let changed = UserDefaults.standard.object(forKey: RefreshPlan.changedKey) as? Date
        r.earliestBeginDate = RefreshPlan.delay(hour: Calendar.current.component(.hour, from: Date()),
                                                building: PhoneStore.shared.projects.contains(where: \.building),
                                                sinceChange: changed.map { Date().timeIntervalSince($0) })
            .map { Date().addingTimeInterval($0) }
        do { try BGTaskScheduler.shared.submit(r); scheduleError = nil }
        catch let e as BGTaskScheduler.Error where e.code == .unavailable {
            scheduleError = L("Background App Refresh is off for Deploy Center (or Low Power Mode is on). Turn it on in Settings › General › Background App Refresh.",
                              "Hintergrundaktualisierung ist für Deploy Center aus (oder der Stromsparmodus ist an). Einschalten unter Einstellungen › Allgemein › Hintergrundaktualisierung.")
        } catch {
            // The system's words get a context and the app's language around them (IDEEN-74 ui 1590).
            scheduleError = L("Background check could not be scheduled: ", "Hintergrundprüfung ließ sich nicht planen: ") + error.localizedDescription
        }
    }

    /// iOS gives a refresh about 30 seconds; the load gets this much of it, the notes the rest.
    static let budget: Duration = .seconds(22)

    /// Reads the lists, updates the widget, and notes what newly waits or failed. No server: iOS decides when.
    /// The app's own store, so the list is fresh on return. A load that runs out of its time budget (or that
    /// iOS cancels) replaces nothing and notes nothing. Calls wait less for retries in here (HTTP.inBackground).
    @MainActor static func run() async {
        schedule()
        // A request made before strict protection was turned on can still run.
        guard Keychain.mayRead(inBackground: true) else { return }
        let store = PhoneStore.shared
        store.forgetKeptTokens()
        await store.refreshLink()   // a cold background launch has not read the Mac's keys yet
        guard !store.demo, store.hasAccount, store.backgroundAllowed else { return }
        UserDefaults.standard.set(Date(), forKey: lastRunKey)
        // Nothing seen yet (first run, or the file is gone): nothing counts as new, no flood of notes.
        let before = readUntold()
        let complete = await withBudget(budget) { await store.reload(inBackground: true) } ?? false
        guard !Task.isCancelled else { return }
        // An expired or revoked key makes every run fail quietly: say it, once a day.
        if store.keyRefused { await notifyRefusedKey(by: store.refusedBy) }
        // The keys work again: a new refusal on the same day is told again (IDEEN-74 ui 1591).
        else if complete { UserDefaults.standard.removeObject(forKey: refusedKey) }
        await notifyKeyExpiry()
        if complete {
            if let before { await store.notifyChanges(from: before) }
            untold.drop()
        }
        // Last: the number on the icon may ask GitHub per project, and no note waits for that.
        await store.updateBadge()
        guard complete else { return }
        schedule()      // again, now that it is known whether a build runs
    }

    /// When the background check last started, for Settings.
    static let lastRunKey = "backgroundLastRun"
    static var lastRun: Date? { UserDefaults.standard.object(forKey: lastRunKey) as? Date }

    /// A token whose end the host has said: one note at 14, 7 and 1 days and one when it is over.
    @MainActor private static func notifyKeyExpiry(now: Date = Date()) async {
        for (host, name) in [("api.github.com", "GitHub"), ("api.vercel.com", "Vercel")] {
            guard let end = KeyHealth.expires(host: host), let step = KeyPolicy.warnStep(end, now: now) else { continue }
            let key = "keyExpiryNoted." + host
            // What was told: [end of the token, step]. Another end is another token.
            let told = UserDefaults.standard.array(forKey: key) as? [Double] ?? []
            let last = told.count == 2 && told[0] == end.timeIntervalSince1970 ? Int(told[1]) : nil
            guard KeyPolicy.shouldNotify(step: step, lastNotified: last) else { continue }
            UserDefaults.standard.set([end.timeIntervalSince1970, Double(step)], forKey: key)
            await Notes.post(L("The \(name) token \(KeyHealth.expiryLine(end, now: now)).", "Das \(name)-Token \(KeyHealth.expiryLine(end, now: now))."),
                             project: nil, id: AppPage.keyNote + "." + name, category: Notes.keyCategory)
        }
    }

    private static let refusedKey = "keyRefusedNotedOn"
    /// One note that a provider refused the key, not one per fetch or day; it is told again after the keys worked. It
    /// names no project.
    @MainActor private static func notifyRefusedKey(by hosts: [String], now: Date = Date()) async {
        guard UserDefaults.standard.object(forKey: refusedKey) == nil else { return }
        UserDefaults.standard.set(now, forKey: refusedKey)
        // Which key to renew: the host is named, no project (IDEEN-74 ui 1592). The note's button opens the key settings (IDEEN-74 ui 1593).
        await Notes.post(QuickWords.refused(by: hosts), project: nil, id: AppPage.keyNote, category: Notes.keyCategory)
    }

    /// In Application Support, not Caches: iOS may empty Caches, and then every waiting project looked new.
    static var lastURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("last-projects.json")
    }
    private static var oldLastURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("last-projects.json")
    }
    /// The list from before the news that is not told yet (UntoldList).
    static var untold: UntoldList { UntoldList(list: lastURL, held: lastURL.deletingLastPathComponent().appendingPathComponent("untold-projects.json")) }
    static func readUntold() -> [PhoneProject]? {
        (try? Data(contentsOf: untold.url)).flatMap { try? JSONDecoder().decode([PhoneProject].self, from: $0) } ?? readLast()
    }
    static func readLast() -> [PhoneProject]? {
        let data = (try? Data(contentsOf: lastURL)) ?? (try? Data(contentsOf: oldLastURL))
        return data.flatMap { try? JSONDecoder().decode([PhoneProject].self, from: $0) }
    }
    /// When each provider's rows were last read in full (a failed read keeps the old time, so rows that are
    /// only remembered do not look fresh). Kept next to the list; "Remove all keys" clears it.
    static let providerTimesKey = "providerLoadedAt"
    static var providerTimes: [String: Date] {
        get { ((UserDefaults.standard.dictionary(forKey: providerTimesKey) as? [String: Double]) ?? [:]).mapValues { Date(timeIntervalSince1970: $0) } }
        set { UserDefaults.standard.set(newValue.mapValues(\.timeIntervalSince1970), forKey: providerTimesKey) }
    }
    /// The age of a list: its oldest provider (the file's date for a list written before providers had their own time).
    static func listAge(_ projects: [PhoneProject], fileDate: Date) -> Date {
        ListAge.of(projects, times: providerTimes, fileDate: fileDate)
    }
    /// The last list with the time it was read: for the list at launch, Siri and Spotlight.
    static func loadLast() -> (projects: [PhoneProject], at: Date)? {
        guard let p = readLast() else { return nil }
        let url = FileManager.default.fileExists(atPath: lastURL.path) ? lastURL : oldLastURL
        let file = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date ?? Date()
        return (p, listAge(p, fileDate: file))
    }
    static func writeLast(_ projects: [PhoneProject]) {
        // Application Support does not exist in a fresh sandbox.
        try? FileManager.default.createDirectory(at: lastURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let kept: [PhoneProject] = HistoryCache.keepsTitles ? projects : projects.map { (p: PhoneProject) -> PhoneProject in
            var x = p
            x.liveMsg = nil; x.headMsg = nil; x.pendingTitles = nil; x.pendingInfo = nil
            return x
        }
        try? JSONEncoder().encode(kept).write(to: lastURL, options: [.atomic, FileProtect.option()])
        // Project names, domains and commit titles: not for iCloud or a device backup.
        var url = lastURL, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
        try? FileManager.default.removeItem(at: oldLastURL)
    }

    /// True when notifications may be shown.
    @discardableResult
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
}
