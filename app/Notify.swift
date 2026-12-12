// Deploy Center — Mac notifications: when a deploy ends, reminders and alarms.

import SwiftUI
import AppKit
import UserNotifications

/// A Mac notification when a deploy ends while the window is in the background.
/// Permission is asked at the first deploy, when a reminder is turned on, or – if neither came first –
/// when the first alarm (stale commits, budget) is due, which may be while the window is in the
/// background. macOS asks the person only once.
/// An ad-hoc build may be refused; then nothing shows.
@MainActor
enum Notify {
    /// Notifications need an app bundle; a bare binary (the tests) would crash asking for them.
    static var available: Bool { Bundle.main.bundleIdentifier != nil }
    static func ask(then: (@Sendable (Bool) -> Void)? = nil) {
        guard available else { then?(false); return }
        // The same single request as `add`: the first deploy asks from both places at once.
        Task { then?(await authorized()) }
    }
    /// A reminder the person set up themselves: shown whether or not the window is in front.
    /// Quiet hours hold it back too. `then` (main actor) gets whether the notification was really
    /// handed to the system, so a caller marks it as sent only then.
    static func remind(_ title: String, _ body: String, id: String = NotifyRouter.reminderId, then: (@MainActor (Bool) -> Void)? = nil) {
        let d = UserDefaults.standard
        // A Focus filter set to "only failures" holds reminders back too (FocusFilter.swift).
        guard available, !QuietHours.current(d).isQuiet(), FocusRule.current(d)?.failuresOnly != true else {
            then?(false); return
        }
        // "Neutral notifications" holds for reminders, sessions and the day and week summaries too: they carry
        // project names, pull request titles and branches of private repos.
        let n = neutralText(title, body, failed: false, neutral: d.bool(forKey: "neutralNotifications"))
        add(n.title, n.body, id: id, then: then)
    }
    /// The lock-screen text: the real one, or (neutral) a note that something happened.
    static func neutralText(_ title: String, _ body: String, failed: Bool, neutral: Bool) -> (title: String, body: String) {
        guard neutral else { return (title, body) }
        return (failed ? L("A deploy needs a look", "Ein Deploy braucht einen Blick") : L("Deploy Center", "Deploy Center"),
                L("Open Deploy Center for details.", "Details im Deploy Center."))
    }
    /// One authorization request at a time: two alarms at once would ask twice.
    private static var authorization: Task<Bool, Never>?
    private static func authorized() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return true
        case .notDetermined:
            if let t = authorization { return await t.value }
            let t = Task { (try? await center.requestAuthorization(options: [.alert, .sound])) == true }
            authorization = t
            let ok = await t.value
            authorization = nil
            return ok
        default: return false
        }
    }
    /// `project`: a click on it shows that project in the window. `key` (Store.key) with `failed`:
    /// the notification has "Show log" (and with `rollBack`, a live site that is broken, "Roll back …"),
    /// which open the window there; nothing runs by itself.
    /// `autoOn` with `key`: auto-deploy came back on; the notification offers "Turn off".
    static func post(_ title: String, _ body: String, project: String? = nil, key: String? = nil, failed: Bool = false, rollBack: Bool = false, autoOn: Bool = false, silent: Bool = false) {
        let d = UserDefaults.standard
        guard available, !windowInFront, d.object(forKey: "notifications") as? Bool ?? true else { return }
        // A Focus filter (FocusFilter.swift): only the chosen projects, or only failures; a broken live site gets through.
        if let rule = FocusRule.current(d), !rule.allows(key: key, failed: failed, urgent: rollBack) { return }
        // Quiet hours (Settings → Notifications): only failures still come.
        let inQuiet = QuietHours.current(d).isQuiet()
        if !failed, inQuiet {
            // Kept, and delivered as one note when the quiet hours end (the same id replaces the earlier note).
            let held = QuietDigest.adding(title + (body.isEmpty ? "" : ": " + body), to: d.stringArray(forKey: QuietDigest.key) ?? [])
            d.set(held, forKey: QuietDigest.key)
            let n = QuietDigest.note(held, neutral: d.bool(forKey: "neutralNotifications"))
            add(n.title, n.body, id: QuietDigest.id, after: QuietDigest.seconds(until: d.integer(forKey: "quietTo")))
            return
        }
        // Outside the quiet hours the earlier note has been delivered: start the next night empty.
        if !inQuiet, d.object(forKey: QuietDigest.key) != nil { d.removeObject(forKey: QuietDigest.key) }
        // Settings → General: a notification on the lock screen says that something happened, not which project.
        let neutral = d.bool(forKey: "neutralNotifications")
        let (title, body) = neutralText(title, body, failed: failed, neutral: neutral)
        let category = autoOn && key != nil ? NotifyRouter.autoOnCategory
            : failed && key != nil ? (rollBack ? NotifyRouter.brokenCategory : NotifyRouter.failedCategory) : nil
        // A failure keeps one note per project (a newer one replaces it); anything else stacks.
        add(title, body, id: failed && key != nil ? failNotePrefix + key! : UUID().uuidString, category: category, project: project, key: key, silent: silent)
        // A failure nobody looked at comes back once, 30 minutes later (Settings), unless the app was opened.
        if failed, let key, d.bool(forKey: "remindFailures") {
            // The repeat does not wake anyone in quiet hours: it waits for them to end.
            let due = Date().addingTimeInterval(30 * 60)
            let q = (from: d.integer(forKey: "quietFrom"), to: d.integer(forKey: "quietTo"))
            let wait = quiet(hour: Calendar.current.component(.hour, from: due), from: q.from, to: q.to)
                ? max(30 * 60, QuietDigest.seconds(until: q.to)) : 30 * 60
            add(L("Still failing: ", "Immer noch fehlgeschlagen: ") + title, body, id: escalationPrefix + key,
                category: category, project: project, key: key, after: wait)
        }
    }
    /// The person is looking at the app: active and a visible, key window (not just the app being frontmost in the menu bar).
    static var windowInFront: Bool {
        guard NSApp.isActive, let w = NSApp.keyWindow else { return false }
        return w.isVisible && !w.isMiniaturized
    }
    /// Whether a `post` that is not a failure would show now (the window in the background, the
    /// switch on, outside quiet hours).
    static var wouldShow: Bool {
        let d = UserDefaults.standard
        return available && !windowInFront && d.object(forKey: "notifications") as? Bool ?? true
            && !QuietHours.current(d).isQuiet()
    }
    /// The quiet hours changed: a held digest is scheduled again for the new end, or dropped when quiet hours went off.
    static func rescheduleDigest() {
        guard available else { return }
        let d = UserDefaults.standard
        let held = d.stringArray(forKey: QuietDigest.key) ?? []
        let from = d.integer(forKey: "quietFrom"), to = d.integer(forKey: "quietTo")
        guard !held.isEmpty, from != to else { remove(QuietDigest.id); return }
        let n = QuietDigest.note(held, neutral: d.bool(forKey: "neutralNotifications"))
        add(n.title, n.body, id: QuietDigest.id, after: QuietDigest.seconds(until: to))
    }
    /// After wake: a digest whose quiet hours ended in sleep is delivered now (see `QuietDigest.catchUp`), once.
    static func catchUpDigest() {
        guard available else { return }
        let d = UserDefaults.standard
        let held = d.stringArray(forKey: QuietDigest.key) ?? []
        guard QuietDigest.catchUp(held: held, quiet: QuietHours.current(d)) else { return }
        let n = QuietDigest.note(held, neutral: d.bool(forKey: "neutralNotifications"))
        add(n.title, n.body, id: QuietDigest.id, after: 1)
        d.removeObject(forKey: QuietDigest.key)
    }
    static let escalationPrefix = "again|"
    static let failNotePrefix = "failed|"
    static let soundsKey = "resultSounds"
    /// The second reminders that wait: gone once the person is back in the app, or the project ran again.
    static func dropEscalations(_ key: String? = nil) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        if let key { center.removePendingNotificationRequests(withIdentifiers: [escalationPrefix + key]); return }
        center.getPendingNotificationRequests { reqs in
            center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix(escalationPrefix) })
        }
    }
    /// Back in the app: the success notes (a `post` without failure has a UUID as id) that stacked up in the
    /// Notification Center are cleared. Failures, countdowns and reminders stay until the person dismisses them.
    static func clearDeliveredSuccesses() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { list in
            let ids = list.map(\.request.identifier).filter { UUID(uuidString: $0) != nil }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
    /// Whether `hour` (0–23) is inside quiet hours from `from` to `to` (both 0: off). 22 to 7 runs over midnight.
    nonisolated static func quiet(hour: Int, from: Int, to: Int) -> Bool {
        guard from != to else { return false }
        return from < to ? (from..<to).contains(hour) : (hour >= from || hour < to)
    }
    /// The countdown before an automatic rollback: shown even with the window in front, with Cancel.
    static func countdown(_ title: String, _ body: String, id: String) {
        add(title, body, id: id, category: NotifyRouter.rollbackCategory)
    }
    static func remove(_ id: String) {
        guard available else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
    /// Asks first only when the person was never asked, so the first alarm of a run is not lost.
    private static func add(_ title: String, _ body: String, id: String, category: String? = nil, project: String? = nil,
                            key: String? = nil, after: TimeInterval? = nil, silent: Bool = false,
                            then: (@MainActor (Bool) -> Void)? = nil) {
        guard available else { then?(false); return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard await authorized() else { then?(false); return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body
            // A deploy's end with the result sounds on already rang once.
            c.sound = silent ? nil : .default
            if let category { c.categoryIdentifier = category }
            // A broken production and the rollback countdown must get through a Focus mode.
            if category == NotifyRouter.brokenCategory || category == NotifyRouter.rollbackCategory { c.interruptionLevel = .timeSensitive }
            var info: [String: String] = [:]
            if let project { info["project"] = project }
            if let key { info["key"] = key }
            c.userInfo = info
            // Many deploys ending together are one stack in Notification Center, not a wall.
            // One stack per platform; the summary line names the project.
            if category != NotifyRouter.rollbackCategory && id != NotifyRouter.reminderId {
                c.threadIdentifier = key.flatMap { $0.split(separator: "/").first.map { "deploys-" + $0 } } ?? "deploys"
                if let project { c.summaryArgument = project }
            }
            let trigger = after.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
            do { try await center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger)); then?(true) }
            catch {
                // Nothing may go missing without a trace: the system refuses past 64 pending requests or when the permission was withdrawn.
                Log.write("notification not delivered (\(id)): \(error.localizedDescription)")
                then?(false)
            }
        }
    }
}

/// The Cancel button of the rollback countdown, and the countdown shown while the app is in front.
/// Other notifications behave as before: not shown while the app is in front.
final class NotifyRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotifyRouter()
    static let rollbackCategory = "rollback-countdown"
    /// The daily reminder: the person asked for it, so it shows with the app in front too.
    static let reminderId = "daily-reminder"
    static func showsInFront(_ n: UNNotificationRequest) -> Bool {
        n.content.categoryIdentifier == rollbackCategory || n.identifier == reminderId
    }
    static let cancelAction = "cancel-rollback"
    static let failedCategory = "deploy-failed"
    static let brokenCategory = "live-broken"
    static let logAction = "show-log"
    static let rollbackAction = "ask-rollback"
    static let autoOnCategory = "auto-on-again"
    static let autoOffAction = "auto-off"
    /// "Show log" / "Roll back …" of a failure, with the project's key: the window opens there.
    var onAction: (@MainActor (_ action: String, _ key: String) -> Void)?
    /// Gets the notification's id when Cancel is clicked.
    var onCancel: (@MainActor (String) -> Void)?
    /// A click on the notification itself, with the project it names (if any).
    var onOpen: (@MainActor (String?) -> Void)?

    func install() {
        let center = UNUserNotificationCenter.current()
        let cancel = UNNotificationAction(identifier: Self.cancelAction, title: L("Cancel", "Abbrechen"), options: [])
        let log = UNNotificationAction(identifier: Self.logAction, title: L("Show log", "Log zeigen"), options: [.foreground])
        let back = UNNotificationAction(identifier: Self.rollbackAction, title: L("Roll back …", "Zurückrollen …"), options: [.foreground])
        let off = UNNotificationAction(identifier: Self.autoOffAction, title: L("Turn off", "Ausschalten"), options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.rollbackCategory, actions: [cancel],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.failedCategory, actions: [log],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.brokenCategory, actions: [log, back],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.autoOnCategory, actions: [off],
                                                                 intentIdentifiers: [], options: [])])
        center.delegate = self
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.showsInFront(notification.request) ? [.banner, .sound] : [])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == Self.cancelAction { Task { @MainActor in self.onCancel?(id) } }
        else if [Self.logAction, Self.rollbackAction, Self.autoOffAction].contains(response.actionIdentifier), let key = info["key"] as? String {
            let a = response.actionIdentifier
            Task { @MainActor in self.onAction?(a, key) }
        }
        else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let project = response.notification.request.content.userInfo["project"] as? String
            Task { @MainActor in self.onOpen?(project) }
        }
        completionHandler()
    }
}
