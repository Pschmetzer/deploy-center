// Deploy Center for iPhone — Schedules the daily summary as a local notification. Its text is fixed when it is
// scheduled, so every load replaces it. Counts only, no project names.

import Foundation
import UserNotifications

enum MorningSummaryNote {
    static func cancel() { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [MorningSummary.id]) }

    @MainActor static func schedule(_ projects: [PhoneProject], demo: Bool) async {
        cancel()
        let d = UserDefaults.standard
        guard d.bool(forKey: "notify"), d.bool(forKey: MorningSummary.onKey), !demo else { return }
        let muted = Set(d.stringArray(forKey: NoteChoice.mutedKey) ?? []), snoozed = Snooze.active()
        let mine = projects.filter { !muted.contains($0.key) }
        let asOf = (PhoneStore.shared.loadedAt ?? Date()).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        guard let text = MorningSummary.text(waiting: mine.filter { $0.waits && snoozed[$0.key] == nil }.count,
                                             failed: mine.filter(\.failed).count, asOf: asOf),
              let at = MorningSummary.next(after: Date(), minute: d.object(forKey: MorningSummary.timeKey) as? Int ?? MorningSummary.defaultTime)
        else { return }
        let m = Calendar.current.dateComponents([.hour, .minute], from: at)
        guard SummaryRules.allowed(minute: (m.hour ?? 0) * 60 + (m.minute ?? 0), quietOn: d.bool(forKey: QuietHours.onKey),
                                   from: d.object(forKey: QuietHours.fromKey) as? Int ?? QuietHours.defaultFrom, to: d.object(forKey: QuietHours.toKey) as? Int ?? QuietHours.defaultTo) else { return }
        // "Mute for today" also holds for a summary due today.
        if let until = d.object(forKey: Notes.mutedKey) as? Date, at < until { return }
        let c = UNMutableNotificationContent()
        // Yesterday's build cost from the Mac's feed (IDEEN-74 M 961), unless costs are hidden; known only when priced.
        let cost = ManagedConfig.current.costs(user: true) ? PhoneStore.shared.feed.flatMap { $0.fresh() ? CostLogic.yesterday($0) : nil } : nil
        c.title = "Deploy Center"; c.sound = .default
        c.body = NoteEnterprise.summary(text + (cost.map { "\n" + $0 } ?? ""), mode: ManagedConfig.current.preview(user: "full"))
        c.categoryIdentifier = Notes.generalCategory
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: MorningSummary.id, content: c,
                                                          trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }
}

/// The evening note: what went live today and what is still open. Same rules as the morning one.
enum EveningSummaryNote {
    private static let weeklyID = "weekly-report"

    static func cancel() { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [EveningSummary.id, weeklyID]) }

    @MainActor static func schedule(_ projects: [PhoneProject], demo: Bool) async {
        cancel()
        let d = UserDefaults.standard
        guard d.bool(forKey: "notify"), d.bool(forKey: EveningSummary.onKey), !demo else { return }
        // With the evening summary: Friday 16:00, the week's report is ready (IDEEN-74 N).
        if let at = ReportExtras.nextReady(after: Date(), zone: .current) {
            let c = UNMutableNotificationContent()
            c.title = "Deploy Center"; c.sound = .default; c.body = ReportExtras.readyNote
            c.categoryIdentifier = Notes.generalCategory
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: weeklyID, content: c,
                                                              trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
        let muted = Set(d.stringArray(forKey: NoteChoice.mutedKey) ?? []), snoozed = Snooze.active()
        let mine = projects.filter { !muted.contains($0.key) }
        let asOf = (PhoneStore.shared.loadedAt ?? Date()).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        guard let text = EveningSummary.text(live: EveningSummary.liveToday(mine.map(\.liveAt)),
                                             waiting: mine.filter { $0.waits && snoozed[$0.key] == nil }.count,
                                             failed: mine.filter(\.failed).count, asOf: asOf),
              let at = MorningSummary.next(after: Date(), minute: d.object(forKey: EveningSummary.timeKey) as? Int ?? EveningSummary.defaultTime)
        else { return }
        let m = Calendar.current.dateComponents([.hour, .minute], from: at)
        guard SummaryRules.allowed(minute: (m.hour ?? 0) * 60 + (m.minute ?? 0), quietOn: d.bool(forKey: QuietHours.onKey),
                                   from: d.object(forKey: QuietHours.fromKey) as? Int ?? QuietHours.defaultFrom, to: d.object(forKey: QuietHours.toKey) as? Int ?? QuietHours.defaultTo) else { return }
        if let until = d.object(forKey: Notes.mutedKey) as? Date, at < until { return }
        let c = UNMutableNotificationContent()
        c.title = "Deploy Center"; c.sound = .default
        c.body = NoteEnterprise.summary(text, mode: ManagedConfig.current.preview(user: "full"))
        c.categoryIdentifier = Notes.generalCategory
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: EveningSummary.id, content: c,
                                                          trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }
}
