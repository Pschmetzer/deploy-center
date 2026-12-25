// Deploy Center — Mac notifications: when a deploy ends, reminders and alarms.

import SwiftUI
import AppKit
import UserNotifications

/// Defaults keys used in several files.
enum PrefKeys {
    static let sessionNotifications = "sessionNotifications"
    static let neutralNotifications = "neutralNotifications"
}

/// A Mac notification when a deploy ends while the window is in the background.
/// Permission is asked at the first deploy, when a reminder is turned on, or – if neither came first –
/// when the first alarm (stale commits, budget) is due, which may be while the window is in the
/// background. macOS asks the person only once.
/// An ad-hoc build may be refused; then nothing shows.
@MainActor
enum Notify {
    /// Notifications need an app bundle; a bare binary (the tests) would crash asking for them.
    static var available: Bool { Bundle.main.bundleIdentifier != nil }
    /// "Latest messages": every note goes there too, so one that was swiped away is still found. Set at launch.
    static var record: (@MainActor (Store.Message) -> Void)?
    static func keep(_ title: String, _ body: String, ok: Bool, key: String? = nil, link: URL? = nil) {
        var m = Store.Message(date: Date(), text: LogTools.maskSecrets(title + (body.isEmpty ? "" : " – " + body)), ok: ok, project: key)
        m.link = link?.absoluteString
        record?(m)
    }
    /// A click on a note or on its line in the list.
    static func follow(_ u: URL) { if u.scheme == "deploycenter" { NSWorkspace.shared.open(u) } else { SafeLink.open(u) } }
    static func ask(then: (@Sendable (Bool) -> Void)? = nil) {
        guard available else { then?(false); return }
        // The same single request as `add`: the first deploy asks from both places at once.
        Task { then?(await authorized()) }
    }
    /// Quiet hours, or a Focus filter set to "only failures" (FocusFilter.swift): reminders are held back. A caller
    /// that remembers what it told asks here first and marks nothing while this is true.
    static func held(_ d: UserDefaults = .standard) -> Bool { QuietHours.current(d).isQuiet() || FocusRule.current(d)?.failuresOnly == true }
    /// A reminder the person set up themselves: shown whether or not the window is in front.
    /// Quiet hours hold it back too. `then` (main actor) gets whether the notification was really
    /// handed to the system, so a caller marks it as sent only then.
    static func remind(_ title: String, _ body: String, id: String = NotifyRouter.reminderId, failed: Bool = false, then: (@MainActor (Bool) -> Void)? = nil) {
        let d = UserDefaults.standard
        let quiet = held(d)
        // Held back with `then`: not listed either, the caller tells it again afterwards.
        guard !quiet || then == nil else { then?(false); return }
        // A note about a cloud session offers its pull request and muting the repo.
        var category: String?, info: [String: String] = [:]
        if let s = SessionNote.parse(id) {
            guard !SessionMute.all(d).contains(s.repo) else { then?(false); return }
            let row = SessionsWatch.shared.report?.sessions.first { "sessions-" + SessionsNews.key($0) == id }
            category = NotifyRouter.sessionCategory
            info = ["repo": s.repo, "url": row?.url ?? s.searchURL?.absoluteString ?? ""]
        }
        keep(title, body, ok: !failed, link: NotifyTarget.url(id: id, info: info))
        // Without `then` nobody tells it again: listed above, but it does not ring.
        guard available, !quiet else { then?(false); return }
        // "Neutral notifications" holds for reminders, sessions and the day and week summaries too: they carry
        // project names, pull request titles and branches of private repos.
        let n = neutralText(title, body, failed: false, neutral: d.bool(forKey: PrefKeys.neutralNotifications))
        add(n.title, n.body, id: id, category: category, extra: info, then: then)
    }
    /// A note for later (the end of an allowance); the same id replaces the one that waits.
    static func schedule(_ title: String, _ body: String, id: String, after: TimeInterval) {
        let d = UserDefaults.standard
        guard available, after > 0, d.object(forKey: "notifications") as? Bool ?? true else { return }
        // Quiet hours hold a note that would ring at night until they end, like `post` and `remind` do.
        var after = after
        let quiet = QuietHours.current(d), fireAt = Date().addingTimeInterval(after)
        if quiet.isQuiet(fireAt) { after += quiet.endsIn(fireAt) }
        let n = neutralText(title, body, failed: false, neutral: d.bool(forKey: PrefKeys.neutralNotifications))
        add(n.title, n.body, id: id, after: after)
    }
    /// The lock-screen text: the real one, or (neutral) a note that something happened.
    static func neutralText(_ title: String, _ body: String, failed: Bool, neutral: Bool) -> (title: String, body: String) {
        guard neutral else { return (title, body) }
        return (failed ? L("A deploy needs a look", "Ein Deploy braucht einen Blick") : L("Deploy Center", "Deploy Center"),
                L("Open Deploy Center for details.", "Details im Deploy Center."))
    }
    /// One authorization request at a time: two alarms at once would ask twice.
    private static var authorization: Task<Bool, Never>?
    /// A yes is remembered for a minute: a run of many deploys asks the system once, not once each.
    private static var authorizedUntil = Date.distantPast
    private static func authorized() async -> Bool {
        if Date() < authorizedUntil { return true }
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: authorizedUntil = Date().addingTimeInterval(60); return true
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
    /// A new high Codex finding: a click opens it in the Info Center. Not in quiet hours: the number is in the menu bar.
    static func postFinding(_ title: String, _ body: String, id: String) {
        keep(title, body, ok: true, link: URL(string: "deploycenter://info?finding=\(id)"))
        let d = UserDefaults.standard
        guard available, !QuietHours.current(d).isQuiet() else { return }
        let t = neutralText(title, body, failed: false, neutral: d.bool(forKey: PrefKeys.neutralNotifications))
        add(t.title, t.body, id: "codex-finding", extra: ["finding": id])
    }
    /// `project`: a click on it shows that project in the window. `key` (Store.key) with `failed`:
    /// the notification has "Show log" (and with `rollBack`, a live site that is broken, "Roll back …"),
    /// which open the window there; nothing runs by itself.
    /// `autoOn` with `key`: auto-deploy came back on; the notification offers "Turn off".
    /// With the window in front nothing is posted and no second reminder is made: the person sees the failure.
    static func post(_ title: String, _ body: String, project: String? = nil, key: String? = nil, failed: Bool = false, rollBack: Bool = false, autoOn: Bool = false, silent: Bool = false, unknown: Bool = false, listed: Bool = true) {
        // Before anything holds it back. `listed: false`: the caller writes its own line.
        if listed { keep(title, body, ok: !failed, key: key) }
        let d = UserDefaults.standard
        let inQuiet = QuietHours.current(d).isQuiet()
        let decision = delivery(available: available, windowInFront: windowInFront,
                                allowed: allowed(key: key, failed: failed, urgent: rollBack, d), failed: failed, quiet: inQuiet)
        if decision == .skip { return }
        // Quiet hours (Settings → Notifications): only failures still come.
        if decision == .hold {
            // Kept, and delivered as one note when the quiet hours end (the same id replaces the earlier note).
            // With "neutral notifications" on, no project name is written to the settings either.
            let line = d.bool(forKey: PrefKeys.neutralNotifications) ? L("An update", "Eine Meldung")
                : title + (body.isEmpty ? "" : ": " + body)
            let held = QuietDigest.adding(line, to: d.stringArray(forKey: QuietDigest.key) ?? [])
            d.set(held, forKey: QuietDigest.key)
            let n = QuietDigest.note(held, neutral: d.bool(forKey: PrefKeys.neutralNotifications))
            let wait = QuietDigest.seconds(until: d.integer(forKey: "quietTo"))
            d.set(Date().timeIntervalSince1970 + wait, forKey: QuietDigest.dueKey)
            add(n.title, n.body, id: QuietDigest.id, after: wait)
            return
        }
        // Outside the quiet hours the earlier note has been delivered: start the next night empty.
        if !inQuiet, d.object(forKey: QuietDigest.key) != nil { d.removeObject(forKey: QuietDigest.key) }
        // Settings → General: a notification on the lock screen says that something happened, not which project.
        let neutral = d.bool(forKey: PrefKeys.neutralNotifications)
        let (title, body) = neutralText(title, body, failed: failed, neutral: neutral)
        let category = autoOn && key != nil ? NotifyRouter.autoOnCategory
            : failed && key != nil ? (rollBack ? NotifyRouter.brokenCategory : unknown ? NotifyRouter.unknownCategory : NotifyRouter.failedCategory)
            : key != nil ? NotifyRouter.liveCategory : nil
        // A failure keeps one note per project (a newer one replaces it). Successes that follow each other (a queue,
        // a speed round) become one note that lists them; anything else stacks.
        if !failed, !autoOn, key != nil {
            batch = adding(title, to: batch)
            if batch.count > 1 {
                let n = batchNote(batch.map(\.title))
                // From the third on the note only changes: a long run does not ping once per project.
                add(n.title, n.body, id: batchId, silent: silent || batch.count > 2)
                return
            }
            add(title, body, id: batchId, category: category, project: project, key: key, silent: silent)
        } else {
            add(title, body, id: failed && key != nil ? failNotePrefix + key! : UUID().uuidString, category: category, project: project, key: key, silent: silent)
        }
        // A failure nobody looked at comes back once, later (30 minutes unless Settings says otherwise), unless the app was opened.
        if failed, let key, d.bool(forKey: "remindFailures") {
            // The repeat does not wake anyone in quiet hours: it waits for them to end.
            let wait = repeatWait(Double(remindMinutes(d.object(forKey: "remindFailuresMinutes") as? Int)) * 60, from: d.integer(forKey: "quietFrom"), to: d.integer(forKey: "quietTo"))
            // Neutral: "A deploy still needs a look", not "Still failing: A deploy needs a look".
            let again = neutral ? L("A deploy still needs a look", "Ein Deploy braucht noch einen Blick")
                : (unknown ? L("Still unclear: ", "Immer noch unklar: ") : L("Still failing: ", "Immer noch fehlgeschlagen: ")) + title
            add(again, body, id: escalationPrefix + key,
                category: category, project: project, key: key, after: wait)
        }
    }
    /// What `post` does with a note, decided apart from the system calls: nothing (`skip`: no app bundle, the window
    /// is in front, or the switch / Focus filter says no), kept for the quiet hours' end (`hold`: not a failure during
    /// quiet hours), or shown (`show`). "Neutral" only changes the words (`neutralText`), never this decision.
    enum Delivery: Equatable { case skip, hold, show }
    nonisolated static func delivery(available: Bool, windowInFront: Bool, allowed: Bool, failed: Bool, quiet: Bool) -> Delivery {
        guard available, !windowInFront, allowed else { return .skip }
        return !failed && quiet ? .hold : .show
    }
    /// Minutes until an unseen failure is repeated: the picker's value, 30 when unset; clamped so a stray value cannot mean "now".
    nonisolated static func remindMinutes(_ stored: Int?) -> Int { min(max(stored ?? 30, 5), 480) }
    static let batchId = "live-batch"
    /// The successes of the last ten minutes, newest last (see `post`).
    private static var batch: [(at: Date, title: String)] = []
    nonisolated static func adding(_ title: String, to held: [(at: Date, title: String)], now: Date = Date()) -> [(at: Date, title: String)] {
        Array((held.filter { now.timeIntervalSince($0.at) < 600 } + [(now, title)]).suffix(50))
    }
    nonisolated static func batchNote(_ titles: [String], shown: Int = 6) -> (title: String, body: String) {
        var lines = Array(titles.reversed().prefix(shown))
        if titles.count > shown { lines.append(L("and \(titles.count - shown) more", "und \(titles.count - shown) weitere")) }
        return (L("\(titles.count) updates", "\(titles.count) Meldungen"), lines.joined(separator: "\n"))
    }
    /// The person is looking at the app: active and a visible, key window (not just the app being frontmost in the menu bar).
    static var windowInFront: Bool {
        // No NSApp without an application (the tests' binary): no window then.
        guard let app = NSApp, app.isActive, let w = app.keyWindow else { return false }
        // Only where a toast is seen: not Settings, the report or the disk window.
        let id = (w.sheetParent ?? w).identifier?.rawValue ?? ""
        return w.isVisible && !w.isMiniaturized && (id.hasPrefix("main") || id.hasPrefix("project"))
    }
    /// The switch and the Focus filter (FocusFilter.swift: only the chosen projects, or only failures;
    /// a broken live site gets through). `post` and `wouldShow` share it, so they cannot disagree.
    nonisolated static let mutedKey = "mutedProjects"
    static func isMuted(_ key: String, _ d: UserDefaults = .standard) -> Bool { (d.stringArray(forKey: mutedKey) ?? []).contains(key) }
    static func toggleMuted(_ key: String, _ d: UserDefaults = .standard) {
        var set = Set(d.stringArray(forKey: mutedKey) ?? [])
        if set.remove(key) == nil { set.insert(key) }
        d.set(set.sorted(), forKey: mutedKey)
    }
    nonisolated static let failuresOnlyKey = "failuresOnlyProjects"
    static func isFailuresOnly(_ key: String, _ d: UserDefaults = .standard) -> Bool { (d.stringArray(forKey: failuresOnlyKey) ?? []).contains(key) }
    static func toggleFailuresOnly(_ key: String, _ d: UserDefaults = .standard) {
        var set = Set(d.stringArray(forKey: failuresOnlyKey) ?? [])
        if set.remove(key) == nil { set.insert(key) }
        d.set(set.sorted(), forKey: failuresOnlyKey)
    }
    nonisolated static let mutedUntilKey = "mutedProjectsUntil"
    /// The end of a mute for some days, nil when there is none or it has passed.
    static func mutedUntil(_ key: String, _ d: UserDefaults = .standard, now: Date = Date()) -> Date? {
        guard let end = (d.dictionary(forKey: mutedUntilKey) as? [String: Double])?[key], end > now.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: end)
    }
    /// Mutes the project for `days` days; nil ends the mute.
    static func mute(_ key: String, days: Int?, _ d: UserDefaults = .standard, now: Date = Date()) {
        var ends = (d.dictionary(forKey: mutedUntilKey) as? [String: Double]) ?? [:]
        ends = ends.filter { $0.value > now.timeIntervalSince1970 }
        ends[key] = days.map { now.timeIntervalSince1970 + Double($0) * 86400 }
        d.set(ends, forKey: mutedUntilKey)
    }
    static func allowed(key: String?, failed: Bool, urgent: Bool = false, _ d: UserDefaults = .standard, now: Date = Date()) -> Bool {
        guard d.object(forKey: "notifications") as? Bool ?? true else { return false }
        // The project's own rule from the row's menu: muted (for good or until a date), or failures only.
        // A broken live site and a rollback countdown get through both.
        if !urgent, let key {
            if isMuted(key, d) || mutedUntil(key, d, now: now) != nil { return false }
            if !failed && isFailuresOnly(key, d) { return false }
        }
        return FocusRule.current(d, now: now)?.allows(key: key, failed: failed, urgent: urgent) ?? true
    }
    /// Whether a `post` that is not a failure and not about one project would show now (the window in
    /// the background, the switch and the Focus filter allow it, outside quiet hours).
    static var wouldShow: Bool {
        available && !windowInFront && allowed(key: nil, failed: false) && !QuietHours.current().isQuiet()
    }
    /// How long a repeat waits: `delay`, or until the quiet hours end when it would fall into them.
    nonisolated static func repeatWait(_ delay: TimeInterval, from: Int, to: Int, now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        guard quiet(hour: calendar.component(.hour, from: now.addingTimeInterval(delay)), from: from, to: to) else { return delay }
        return max(delay, QuietDigest.seconds(until: to, now: now, calendar: calendar))
    }
    /// The quiet hours changed: a held digest is scheduled again for the new end, or dropped when quiet hours went off.
    static func rescheduleDigest() {
        guard available else { return }
        let d = UserDefaults.standard
        let held = d.stringArray(forKey: QuietDigest.key) ?? []
        let from = d.integer(forKey: "quietFrom"), to = d.integer(forKey: "quietTo")
        guard !held.isEmpty, from != to else { remove(QuietDigest.id); return }
        let n = QuietDigest.note(held, neutral: d.bool(forKey: PrefKeys.neutralNotifications))
        let wait = QuietDigest.seconds(until: to)
        d.set(Date().timeIntervalSince1970 + wait, forKey: QuietDigest.dueKey)
        add(n.title, n.body, id: QuietDigest.id, after: wait)
    }
    /// After wake: a digest whose quiet hours ended in sleep is delivered now (see `QuietDigest.catchUp`), once.
    static func catchUpDigest() {
        guard available else { return }
        let d = UserDefaults.standard
        let held = d.stringArray(forKey: QuietDigest.key) ?? []
        let due = d.object(forKey: QuietDigest.dueKey) as? Double
        let slept = d.object(forKey: QuietDigest.sleptKey) as? Double
        guard QuietDigest.catchUp(held: held, quiet: QuietHours.current(d), due: due, sleptAt: slept) else {
            // Delivered on time while awake: the held lines are done, so they never come a second time.
            if QuietDigest.stale(due: due, sleptAt: slept), !held.isEmpty, !QuietHours.current(d).isQuiet() {
                d.removeObject(forKey: QuietDigest.key); d.removeObject(forKey: QuietDigest.dueKey)
            }
            return
        }
        d.removeObject(forKey: QuietDigest.dueKey)
        let n = QuietDigest.note(held, neutral: d.bool(forKey: PrefKeys.neutralNotifications))
        add(n.title, n.body, id: QuietDigest.id, after: 1)
        d.removeObject(forKey: QuietDigest.key)
    }
    nonisolated static let escalationPrefix = "again|"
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
        batch = []
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { list in
            let ids = list.map(\.request.identifier).filter { UUID(uuidString: $0) != nil || $0 == "live-batch" }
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
    /// A session waits for the person (SessionAsks): shown even with the app in front; a click brings the window forward.
    static func sessionAsk(_ title: String, _ body: String) {
        keep(title, body, ok: true)
        // Host and account name stay off the lock screen with "Neutral notifications".
        let n = neutralText(title, body, failed: false, neutral: UserDefaults.standard.bool(forKey: PrefKeys.neutralNotifications))
        add(n.title, n.body, id: NotifyRouter.askCategory, category: NotifyRouter.askCategory)
    }
    /// A team agent answered (or failed): a click opens its thread in the Agents window. The link only shows, it sends nothing.
    static func agentReply(_ title: String, _ body: String, thread: UUID, failed: Bool) {
        keep(title, String(body.prefix(200)), ok: !failed, link: URL(string: "deploycenter://agents?thread=\(thread.uuidString)"))
        add(title, String(body.prefix(200)), id: "agent-reply-" + thread.uuidString, extra: ["agentThread": thread.uuidString])
    }
    /// Ids taken back since their last `add`: `add` waits for the permission first, so a countdown
    /// cancelled at once would otherwise still be delivered after its removal.
    private static var withdrawn: Set<String> = []
    static func remove(_ id: String) {
        guard available else { return }
        withdrawn.insert(id)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
    /// Asks first only when the person was never asked, so the first alarm of a run is not lost.
    private static var deniedLogged = false
    private static func add(_ title: String, _ body: String, id: String, category: String? = nil, project: String? = nil,
                            key: String? = nil, after: TimeInterval? = nil, silent: Bool = false, extra: [String: String] = [:],
                            then: (@MainActor (Bool) -> Void)? = nil) {
        guard available else { then?(false); return }
        withdrawn.remove(id)
        Task {
            let center = UNUserNotificationCenter.current()
            let ok = await authorized()
            if !ok, !deniedLogged { deniedLogged = true; Log.write("notifications are off for Deploy Center (System Settings → Notifications): nothing is shown") }
            guard ok, !withdrawn.contains(id) else { then?(false); return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body
            // A deploy's end with the result sounds on already rang once.
            c.sound = silent || !NotifySound.on(category: category, id: id) ? nil : .default
            if let category { c.categoryIdentifier = category }
            // A broken production and the rollback countdown must get through a Focus mode.
            if category == NotifyRouter.brokenCategory || category == NotifyRouter.rollbackCategory || category == NotifyRouter.askCategory { c.interruptionLevel = .timeSensitive }
            var info = extra
            if let project { info["project"] = project }
            if let key { info["key"] = key }
            c.userInfo = info
            // The system's summary lists failures before successes.
            let bad = category == NotifyRouter.failedCategory || category == NotifyRouter.brokenCategory || category == NotifyRouter.rollbackCategory
            c.relevanceScore = bad ? 1.0 : (category == nil ? 0.3 : 0.5)
            if let key { c.targetContentIdentifier = key }
            // Many deploys ending together are one stack in Notification Center, not a wall.
            // One stack per platform; the summary line names the project.
            if category != NotifyRouter.rollbackCategory && id != NotifyRouter.reminderId {
                c.threadIdentifier = key.flatMap { $0.split(separator: "/").first.map { "deploys-" + $0 } } ?? "deploys"
                if let project { c.summaryArgument = project }
            }
            let trigger = after.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
                // Taken back while the system was still adding it.
                if withdrawn.contains(id) { remove(id); then?(false); return }
                then?(true)
            } catch {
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
    /// A session's question, also the id of its one notification.
    static let askCategory = "session-ask"
    @MainActor var onAsk: (() -> Void)?
    /// The daily reminder: the person asked for it, so it shows with the app in front too.
    static let reminderId = "daily-reminder"
    static func showsInFront(_ n: UNNotificationRequest) -> Bool {
        n.content.categoryIdentifier == rollbackCategory || n.content.categoryIdentifier == askCategory || n.identifier == reminderId
    }
    static let cancelAction = "cancel-rollback"
    static let failedCategory = "deploy-failed"
    static let brokenCategory = "live-broken"
    /// The end of a run could not be read: the log and a later look, no "Retry" (it may be live).
    static let unknownCategory = "deploy-unknown"
    static let logAction = "show-log"
    static let rollbackAction = "ask-rollback"
    static let autoOnCategory = "auto-on-again"
    static let autoOffAction = "auto-off"
    /// "Remind me in 1 h" of a failure: handled here, the app is not opened.
    static let snoozeAction = "snooze"
    static let snooze15Action = "snooze15"
    static let snoozeMorningAction = "snoozeMorning"
    static let snoozeActions = [snooze15Action, snoozeAction, snoozeMorningAction]
    /// Seconds until the reminder of a snooze action: 15 minutes, 1 hour, or 08:00 tomorrow.
    nonisolated static func snoozeDelay(_ action: String, now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        switch action {
        case "snooze15": return 15 * 60
        case "snoozeMorning":
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400)
            let eight = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
            return max(60, eight.timeIntervalSince(now))
        default: return 3600
        }
    }
    static let liveCategory = "deploy-live"
    static let openSiteAction = "open-site"
    static let sessionCategory = "cloud-session"
    static let openPRAction = "open-pr"
    static let muteRepoAction = "mute-repo"
    /// "Retry …" (asks like the row's Deploy) and "Fix with Claude" of a failure.
    static let retryAction = "retry-deploy"
    static let fixAction = "fix-claude"
    static let digestAction = "open-messages"
    /// "Show log" / "Roll back …" of a failure, with the project's key: the window opens there.
    var onAction: (@MainActor (_ action: String, _ key: String) -> Void)? { didSet { replay() } }
    /// Gets the notification's id when Cancel is clicked.
    var onCancel: (@MainActor (String) -> Void)? { didSet { replay() } }
    /// A click on the notification itself, with the project it names (if any).
    var onOpen: (@MainActor (String?) -> Void)? { didSet { replay() } }

    /// A click that came before its handler was set waits here.
    enum Tap: Equatable { case cancel(String), action(String, String), open(String?) }
    @MainActor private var waiting: [Tap] = []
    @MainActor func route(_ tap: Tap) {
        switch tap {
        case .cancel(let id): if let f = onCancel { f(id) } else { waiting.append(tap) }
        case .action(let a, let key): if let f = onAction { f(a, key) } else { waiting.append(tap) }
        case .open(let project): if let f = onOpen { f(project) } else { waiting.append(tap) }
        }
    }
    /// Hands the waiting clicks on; one still without a handler waits again.
    @MainActor func flush() {
        let taps = waiting
        waiting = []
        for t in taps { route(t) }
    }
    private func replay() { Task { @MainActor in self.flush() } }

    func install() {
        let center = UNUserNotificationCenter.current()
        let cancel = UNNotificationAction(identifier: Self.cancelAction, title: L("Cancel", "Abbrechen"), options: [])
        let log = UNNotificationAction(identifier: Self.logAction, title: L("Show log", "Log zeigen"), options: [.foreground])
        let back = UNNotificationAction(identifier: Self.rollbackAction, title: L("Roll back …", "Zurückrollen …"), options: [.foreground])
        let off = UNNotificationAction(identifier: Self.autoOffAction, title: L("Turn off", "Ausschalten"), options: [])
        let later = UNNotificationAction(identifier: Self.snoozeAction, title: L("Remind me in 1 h", "In 1 h erinnern"), options: [])
        let later15 = UNNotificationAction(identifier: Self.snooze15Action, title: L("Remind me in 15 min", "In 15 Min. erinnern"), options: [])
        let laterMorning = UNNotificationAction(identifier: Self.snoozeMorningAction, title: L("Remind me tomorrow morning", "Morgen früh erinnern"), options: [])
        let site = UNNotificationAction(identifier: Self.openSiteAction, title: L("Open site", "Seite öffnen"), options: [.foreground])
        let retry = UNNotificationAction(identifier: Self.retryAction, title: L("Retry …", "Nochmal …"), options: [.foreground])
        let fix = UNNotificationAction(identifier: Self.fixAction, title: L("Fix with Claude", "Mit Claude beheben"), options: [.foreground])
        let pull = UNNotificationAction(identifier: Self.openPRAction, title: L("Open pull request", "Pull Request öffnen"), options: [.foreground])
        let mute = UNNotificationAction(identifier: Self.muteRepoAction, title: L("Mute this repo", "Dieses Repo stumm"), options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.sessionCategory, actions: [pull, mute],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.liveCategory, actions: [site],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.rollbackCategory, actions: [cancel],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.failedCategory, actions: [log, retry, fix, later, later15, laterMorning],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.brokenCategory, actions: [log, back, later],
                                                                 intentIdentifiers: [], options: []),
                                          UNNotificationCategory(identifier: Self.unknownCategory, actions: [log, later],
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
        if response.actionIdentifier == Self.cancelAction { Task { @MainActor in self.route(.cancel(id)) } }
        else if id == Self.askCategory { Task { @MainActor in self.onAsk?() } }
        else if Self.snoozeActions.contains(response.actionIdentifier), let key = info["key"] as? String {
            // The same note again under the reminder's id, so opening the app or a new run of the project drops it.
            let d = UserDefaults.standard
            let wait = Notify.repeatWait(Self.snoozeDelay(response.actionIdentifier), from: d.integer(forKey: "quietFrom"), to: d.integer(forKey: "quietTo"))
            center.add(UNNotificationRequest(identifier: Notify.escalationPrefix + key, content: response.notification.request.content,
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)), withCompletionHandler: nil)
        }
        else if id == QuietDigest.id && response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            // The bundle after the quiet hours: the list of the messages, each with its project.
            Task { @MainActor in self.route(.action(Self.digestAction, "")) }
        }
        else if response.actionIdentifier == Self.muteRepoAction, let repo = info["repo"] as? String { SessionMute.add(repo) }
        else if response.actionIdentifier == Self.openPRAction, let s = info["url"] as? String, let url = URL(string: s) {
            Task { @MainActor in SafeLink.open(url) }
        }
        else if [Self.logAction, Self.rollbackAction, Self.autoOffAction, Self.openSiteAction, Self.retryAction, Self.fixAction].contains(response.actionIdentifier), let key = info["key"] as? String {
            let a = response.actionIdentifier
            Task { @MainActor in self.route(.action(a, key)) }
        }
        else if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let t = info["agentThread"] as? String, let u = URL(string: "deploycenter://agents?thread=\(t)") {
            Task { @MainActor in NSWorkspace.shared.open(u) }
        }
        else if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let f = info["finding"] as? String, let u = URL(string: "deploycenter://info?finding=\(f)") {
            Task { @MainActor in NSWorkspace.shared.open(u) }
        }
        // A click on "… failed" opens the build log, like its "Show log" button.
        else if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
                response.notification.request.content.categoryIdentifier == Self.failedCategory, let key = info["key"] as? String {
            Task { @MainActor in self.route(.action(Self.logAction, key)) }
        }
        else if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let u = NotifyTarget.url(id: id, info: info) {
            Task { @MainActor in Notify.follow(u) }
        }
        else if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let project = response.notification.request.content.userInfo["project"] as? String
            Task { @MainActor in self.route(.open(project)) }
        }
        completionHandler()
    }
}
