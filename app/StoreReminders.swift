// Deploy Center — The daily reminder, the day and week summaries and the rollback countdown (moved out of Store.swift).

import SwiftUI
import AppKit

@MainActor
extension Store {
    // MARK: The daily reminder: a notification at the chosen hour when something waits.
    // It reminds; it never deploys by itself.

    func remindIfDue() {
        let d = UserDefaults.standard
        let hour = d.integer(forKey: "reminderHour")   // 0 = off
        // From the hour for three hours: a Mac started at 23:50 does not say "time for the daily deploy".
        let now = Calendar.current.component(.hour, from: Date())
        let today = localDay()
        guard Self.reminderTime(now, at: hour, waited: d.string(forKey: "reminderWaited") == today),
              Self.reminderDay(Date(), weekdaysOnly: d.bool(forKey: "reminderWeekdays")) else { return }
        guard d.string(forKey: "lastReminder") != today else { return }
        let w = waiting
        guard w.projects > 0 else { return }
        // Nobody at the Mac (displays asleep, or nothing touched for ten minutes): it comes on return, the same day.
        let idle = CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) } ?? 0
        if PollPace.screensAsleep || idle >= 600 {
            d.set(today, forKey: "reminderWaited")
            return
        }
        Notify.remind(L("Time for the daily deploy", "Zeit für den täglichen Deploy"), Self.reminderText(w)) { sent in
            if sent { UserDefaults.standard.set(today, forKey: "lastReminder") }
        }
    }

    /// Within three hours of the set hour; later that day only when it had to wait because nobody was there. Pure.
    nonisolated static func reminderTime(_ now: Int, at hour: Int, waited: Bool) -> Bool {
        hour > 0 && now >= hour && (now < hour + 3 || waited)
    }

    /// False on Saturday and Sunday when the reminder is for working days only. Pure.
    nonisolated static func reminderDay(_ date: Date, weekdaysOnly: Bool, calendar: Calendar = .current) -> Bool {
        let day = calendar.component(.weekday, from: date)   // 1 = Sunday, 7 = Saturday
        return !weekdaysOnly || (day != 1 && day != 7)
    }

    /// "3 PRs in 2 projects wait to go live."; commits when no PR is counted.
    nonisolated static func reminderText(_ w: Waiting) -> String {
        let one = w.prs > 0 ? w.prs == 1 : w.commits == 1
        let what = w.prs > 0 ? L(plural(w.prs, "PR", "PRs"), plural(w.prs, "PR", "PRs"))
            : L(plural(w.commits, "commit", "commits"), plural(w.commits, "Commit", "Commits"))
        return L("\(what) in \(plural(w.projects, "project", "projects")) \(one ? "waits" : "wait") to go live.",
                 "\(what) in \(plural(w.projects, "Projekt", "Projekten")) \(one ? "wartet" : "warten") darauf, live zu gehen.")
    }

    /// The day's close (FEA-061) at the hour set, and on Mondays the week before (FEA-101); only
    /// when something ended. From the journal; nothing is sent anywhere.
    /// A refused or held-back notification (no permission, quiet hours) is tried again after a while,
    /// not at every refresh with the whole journal read again.

    func summaryIfDue(now: Date = Date()) {
        weekReportFileIfDue(now: now)
        guard now >= summaryBlockedUntil else { return }
        let d = UserDefaults.standard, cal = Calendar.current
        let hour = d.integer(forKey: "summaryHour")
        if hour > 0, cal.component(.hour, from: now) >= hour, d.string(forKey: "lastSummary") != localDay() {
            let day = localDay()
            // Held while the journal is read off the main thread, so a second call does not send twice.
            summaryBlockedUntil = now.addingTimeInterval(60)
            Task {
                let today = await Task.detached { Journal.load(limit: 500) }.value.filter { cal.isDate($0.at, inSameDayAs: now) }
                summaryBlockedUntil = .distantPast
                if let line = JournalStats.summaryLine(today) {
                    Notify.remind(L("Today", "Heute"), line + JournalFoot.failedNames(today), id: "day-summary") { [weak self] sent in
                        if sent { UserDefaults.standard.set(day, forKey: "lastSummary") } else { self?.summaryBlockedUntil = now.addingTimeInterval(900) }
                    }
                } else { d.set(day, forKey: "lastSummary") }
                weeklySummaryIfDue(now: now)
            }
            return
        }
        weeklySummaryIfDue(now: now)
        goalNoticeIfDue(now: now)
    }

    private func weeklySummaryIfDue(now: Date) {
        let d = UserDefaults.standard, cal = Calendar.current
        // Monday from 9; a Mac that was off on Monday catches up on the next day it runs.
        let lastWeekly = d.string(forKey: "lastWeekly")
        // The same week start as the goals (WeekGoals.mondayStart), so both agree on what "this week" is.
        let monday = WeekGoals.mondayStart(now, calendar: cal) ?? cal.startOfDay(for: now)
        let thisMonday = localDay(monday)
        let weeklyDue = cal.isDate(monday, inSameDayAs: now) || (lastWeekly.map { $0 < thisMonday } ?? false)
        if d.bool(forKey: "weeklySummary"), weeklyDue, cal.component(.hour, from: now) >= 9, lastWeekly != localDay() {
            let day = localDay()
            summaryBlockedUntil = now.addingTimeInterval(60)
            Task {
                // Last week is Monday to Monday, also when catching up on a later day and in a week with 167 or
                // 169 hours (the clocks changed): calendar weeks, not 7 × 24 hours back from today.
                let all = await Task.detached { Journal.load(limit: 500) }.value, start = monday
                summaryBlockedUntil = .distantPast
                let weekStart = cal.date(byAdding: .weekOfYear, value: -1, to: start) ?? start.addingTimeInterval(-7 * 86_400)
                let week = all.filter { $0.at >= weekStart && $0.at < start }
                if var line = JournalStats.summaryLine(week) {
                    if let before = WeeklyCompare.beforeNote(all, now: start) { line += " (" + before + ")" }
                    Notify.remind(L("Last week", "Letzte Woche"), line, id: "week-summary") { [weak self] sent in
                        if sent { UserDefaults.standard.set(day, forKey: "lastWeekly") } else { self?.summaryBlockedUntil = now.addingTimeInterval(900) }
                    }
                } else { d.set(day, forKey: "lastWeekly") }
            }
        }
    }

    static let rollbackSeconds = 10
    /// The countdown's real wait, shortened in tests.
    nonisolated(unsafe) static var rollbackNanos: UInt64?
    nonisolated static let rollbackPrefix = "rollback|"

    /// Ten seconds to say no, in a notification and a toast, then production goes back.
    func countDownToRollback(_ item: Item, _ link: String, _ code: Int?) {
        let key = Self.key(item), id = Self.rollbackPrefix + key, n = Self.rollbackSeconds
        guard !observer, rollbackCountdowns[key] == nil else { return }
        let name = Demo.mask(item.name), shownLink = Demo.scrub(link, items: allItems)
        let title = L("\(name) fails its check – rolling back in \(n) s", "\(name) besteht den Check nicht – Zurückrollen in \(n) s")
        Notify.countdown(title, shownLink + " → " + (code.map(String.init) ?? L("no answer", "keine Antwort")), id: id)
        show(Toast(text: title, ok: false, undoLabel: L("Cancel", "Abbrechen"), undo: { [weak self] in self?.cancelRollback(key) },
                   until: Date().addingTimeInterval(Double(n)), urgent: true), logged: true)
        log(Message(date: Date(), text: title + " – " + shownLink, ok: false))
        defer { holdAwake() }
        let checkedId = itemNow(item)?.deployId
        rollbackCountdowns[key] = Task { [weak self] in
            defer { self?.holdAwake() }
            try? await Task.sleep(nanoseconds: Self.rollbackNanos ?? UInt64(n) * 1_000_000_000)
            guard !Task.isCancelled, let self, self.rollbackCountdowns.removeValue(forKey: key) != nil else { return }
            Notify.remove(id)
            let now = self.itemNow(item)
            // A newer deploy (a fix) is queued, waiting or building, or already went out: it is not rolled back.
            let newer = self.queue.contains { Self.key($0.item) == Self.key(item) }
            guard Self.rollbackStillDue(now, checkedId: checkedId, newerQueued: newer) else {
                self.say(L("Rollback skipped", "Zurückrollen ausgelassen"),
                         L("A newer deploy of \(item.name) is under way or live.", "Ein neuerer Deploy von \(item.name) läuft oder ist live."), ok: true)
                return
            }
            // The automatic rollback does not wait for Touch ID: nobody may be at the Mac.
            self.rollbackNow(now ?? item)
        }
    }
    /// A new deploy of the row ends its countdown without a word: what goes out next is checked anew.
    func dropRollback(_ key: String) {
        guard let t = rollbackCountdowns.removeValue(forKey: key) else { return }
        t.cancel(); Notify.remove(Self.rollbackPrefix + key); holdAwake()
    }

    /// The countdown's rollback only goes ahead while the deploy it checked is still the newest one.
    nonisolated static func rollbackStillDue(_ now: Item?, checkedId: String?, newerQueued: Bool) -> Bool {
        guard let now, !newerQueued, !now.state.isActive else { return false }
        return now.deployId == checkedId
    }
    func cancelRollback(_ key: String) {
        guard let t = rollbackCountdowns.removeValue(forKey: key) else { return }
        t.cancel(); Notify.remove(Self.rollbackPrefix + key); holdAwake()
        say(L("Rollback cancelled", "Zurückrollen abgebrochen"), L("The new deploy stays live.", "Der neue Deploy bleibt live."), ok: true)
    }
}
