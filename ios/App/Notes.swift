// Local notifications: grouped per project, actions on a note, quiet mode.

import Foundation
import UserNotifications

/// Local notifications: grouped in one thread; the same news replaces itself instead of piling up.
/// Actions on a notification: open the project or its log, mute the project, or no more news today (a deploy started here still reports its end).
enum Notes {
    static let category = "deploy-center.news"
    static let waitingCategory = "deploy-center.waiting"
    static let failedCategory = "deploy-center.failed", failedLockedCategory = "deploy-center.failed-locked", generalCategory = "deploy-center.general"
    static let openAction = "open", muteAction = "mute-today", deployAction = "deploy-now"
    static let logAction = "view-log", muteProjectAction = "mute-project", muteHourAction = "mute-hour", seenAction = "seen"
    /// Opens the rollback question in the app; the rollback itself still needs its button and Face ID there.
    static let rollbackAction = "roll-back"
    static let mutedKey = "notesMutedUntil"
    static let keyCategory = "deploy-center.key", settingsAction = "open-settings"
    /// "X is live": the site is one tap away.
    static let liveCategory = "deploy-center.live", siteAction = "open-site"

    static func registerActions() {
        let open = UNNotificationAction(identifier: openAction, title: L("Open", "Öffnen"), options: [.foreground])
        let mute = UNNotificationAction(identifier: muteAction, title: L("Mute for today", "Heute stumm"), options: [])
        // "Deploy": opens the app (it needs the screen for Face ID) and needs the device unlocked. Face ID
        // is asked by the same path as every deploy, so a tap on the note alone starts nothing.
        let deploy = UNNotificationAction(identifier: deployAction, title: L("Deploy with Face ID", "Mit Face ID deployen"),
                                          options: [.foreground, .authenticationRequired])
        let redeploy = UNNotificationAction(identifier: deployAction, title: L("Deploy again with Face ID", "Erneut mit Face ID deployen"),
                                            options: [.foreground, .authenticationRequired])
        let log = UNNotificationAction(identifier: logAction, title: L("View log", "Log ansehen"), options: [.foreground, .authenticationRequired])
        // "A key was refused": straight to the key settings (IDEEN-74 ui 1593).
        let settings = UNNotificationAction(identifier: settingsAction, title: L("Open Settings", "Einstellungen öffnen"), options: [.foreground])
        let rollback = UNNotificationAction(identifier: rollbackAction, title: L("Roll back …", "Zurückrollen …"), options: [.foreground, .authenticationRequired])
        let muteHour = UNNotificationAction(identifier: muteHourAction, title: L("Mute for an hour", "Eine Stunde stumm"), options: [])
        let muteProject = UNNotificationAction(identifier: muteProjectAction, title: L("Mute this project", "Dieses Projekt stumm"), options: [])
        // "Seen" needs no screen, so it works from the watch too: the note is read and nothing else happens.
        let seen = UNNotificationAction(identifier: seenAction, title: L("Seen", "Gesehen"), options: [])
        func category(_ id: String, _ actions: [UNNotificationAction], _ placeholder: String) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: placeholder, options: [])
        }
        let site = UNNotificationAction(identifier: siteAction, title: L("Open site", "Seite öffnen"), options: [.foreground])
        let news = L("Deploy Center news", "Neuigkeit von Deploy Center")
        UNUserNotificationCenter.current().setNotificationCategories([
            category(self.category, [open, seen, muteProject, mute], news),
            category(generalCategory, [open, seen, mute], news),
            category(failedCategory, [log, rollback, redeploy, open, seen, muteHour, muteProject, mute], news),
            // A rule would refuse the deploy: the same actions without "Deploy again" (the note says why).
            category(failedLockedCategory, [log, rollback, open, seen, muteHour, muteProject, mute], news),
            category(waitingCategory, [deploy, open, seen, muteProject, mute], L("A project is waiting", "Ein Projekt wartet")),
            category(keyCategory, [settings, seen, mute], news),
            category(liveCategory, [site, open, seen, muteProject, mute], news)
        ])
    }
    /// The same switch as "Notify for this project" in the project's detail, where it is undone.
    static func muteProject(_ key: String) {
        var muted = UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []
        if !muted.contains(key) { muted.append(key); UserDefaults.standard.set(muted, forKey: NoteChoice.mutedKey) }
    }
    /// For the next hour; a longer mute stays.
    static func muteHour(now: Date = Date()) {
        let d = UserDefaults.standard
        d.set(MuteHour.extend(current: d.object(forKey: mutedKey) as? Date, with: MuteHour.until(from: now)), forKey: mutedKey)
    }
    /// Until the start of tomorrow, in this device's calendar.
    static func muteToday(now: Date = Date()) {
        UserDefaults.standard.set(MuteHour.tomorrow(from: now), forKey: mutedKey)
    }
    static var muted: Bool { (UserDefaults.standard.object(forKey: mutedKey) as? Date).map { Date() < $0 } ?? false }

    /// Asks once, the first time a deploy is followed, when the person never answered: the end of a deploy
    /// is reported even if "Notify" in Settings was never switched on. A "no" is not asked again.
    static var needsAsk: Bool {
        get async { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined }
    }
    static func askOnce() async {
        guard await needsAsk else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func post(_ body: String, project: String?, projectName: String? = nil, id: String? = nil, news: Bool = false,
                     detail: String? = nil, category: String? = nil,
                     sha: String? = nil, refusal: String? = nil, inbox: Bool = true, hiddenBody: String? = nil,
                     urgentAs: String? = nil) async {
        // A summary is ranked like the failure in it (NotePlan.urgent); its own id still replaces it and masks it.
        let rank = urgentAs ?? id
        let onCallFailure = (rank ?? "").hasPrefix("failed:") && OnCallMode.active()
        if news && muted && !onCallFailure { return }
        // With "Unlock on open" or the MDM's requireAppLock the lock screen must not name projects either (IDEEN-12 C23).
        let hide = await PhoneStore.hideNames
        // notificationPreview (MDM): under counts and none no name, no cause line and no summary name.
        let masked = NoteEnterprise.masked(id: id, mode: ManagedConfig.current.preview(user: "full"))
        let plan = NotePlan.make(id: rank, project: project, projectName: projectName, hideNames: hide || masked != nil, refused: refusal != nil)
        let c = UNMutableNotificationContent()
        c.title = masked?.title ?? "Deploy Center"; c.sound = .default
        c.body = masked?.body ?? (hide ? hiddenBody ?? L("A project has news. Open the app.", "Ein Projekt hat Neuigkeiten. App öffnen.") : [body, detail, refusal].compactMap { $0 }.joined(separator: "\n"))
        // One thread per project groups its history; failures rise in the notification summary, news falls.
        c.threadIdentifier = plan.thread
        c.relevanceScore = plan.relevance
        // A failure may interrupt a Focus that allows it; news that something waits or is live does not (IDEEN-12 C24).
        c.interruptionLevel = plan.level == .active ? .active : .passive
        // A failure of a production domain, or any failure on call, breaks through a Focus where iOS allows time-sensitive notes.
        if let rank, rank.hasPrefix("failed:") {
            let failed = project ?? String(rank.dropFirst("failed:".count))
            let hasDomain = await MainActor.run { PhoneStore.shared.projects.first { $0.key == failed }?.domain != nil }
            let allowed = await UNUserNotificationCenter.current().notificationSettings().timeSensitiveSetting == .enabled
            if NoteUrgency.timeSensitive(id: rank, hasDomain: hasDomain, onCall: onCallFailure, allowed: allowed) { c.interruptionLevel = .timeSensitive }
        }
        c.categoryIdentifier = category ?? (project == nil ? generalCategory : id?.hasPrefix("live:") == true ? liveCategory : plan.waiting ? waitingCategory : plan.level == .active ? (plan.redeploy ? failedCategory : failedLockedCategory) : Self.category)
        // The stack's summary line: "3 more notifications from <project>".
        if let name = plan.summaryArgument { c.summaryArgument = name }
        // The commit the note was made for: its deploy action must not ship a newer one (TeamDaily.action).
        if let project { c.userInfo = sha.map { ["project": project, "sha": $0] } ?? ["project": project] }
        let r = UNNotificationRequest(identifier: NotePlan.identifier(id: id, project: project), content: c, trigger: nil)
        try? await UNUserNotificationCenter.current().add(r)
        // The history of this iPhone: the text without the cause line, and never the masked body.
        guard inbox else { return }
        var box = NoteInbox.load(); box.add(noteId: id, text: hide ? c.body : body, project: project); box.save()
        // On the main thread: the open history and the settings' number read it again.
        await MainActor.run { NotificationCenter.default.post(name: .noteInboxChanged, object: nil) }
    }

    /// News that shows no note of its own (one of a summary, quiet hours, "Mute for today"): into the history only,
    /// once a day, so it can still be read.
    static func keep(_ body: String, project: String?, id: String) async {
        let hide = await PhoneStore.hideNames
        var box = NoteInbox.load()
        box.keep(noteId: id, text: hide ? L("A project has news. Open the app.", "Ein Projekt hat Neuigkeiten. App öffnen.") : body, project: project)
        box.save()
        await MainActor.run { NotificationCenter.default.post(name: .noteInboxChanged, object: nil) }
    }
}
