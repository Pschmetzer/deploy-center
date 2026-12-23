// Deploy Center for iPhone — The logic behind Settings → "Data of this app" (IDEEN-74 ui C, 1253–1309): file names,
// texts after an action, what an import holds, resetting settings. Foundation only: ios/test.sh compiles it.

import Foundation

enum AppDataLogic {
    /// "deploy-center-settings-2026-12-19": several backups stay apart in Files (IDEEN-74 ui 1274).
    static func exportName(_ date: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "deploy-center-settings-%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// A list older than a day is shown in the warning color (IDEEN-74 ui 1255).
    static func isStale(_ at: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(at) > 24 * 3600 }

    /// "Cache cleared (1.2 MB freed)." (IDEEN-74 ui 1299).
    static func clearedText(freed: Int, locale: Locale = appLocale) -> String {
        let size = Diagnostics.size(freed, locale: locale)
        return L("Cache cleared (\(size) freed).", "Zwischenspeicher geleert (\(size) frei).")
    }

    /// "22:00" for minute 1320.
    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// What a file holds, for the question before the import: "2 pinned projects, 1 muted project, 3 notes, 5 settings · quiet hours 22:00–07:00" (IDEEN-74 ui 1288).
    static func importText(_ f: SettingsFile) -> String {
        var text = f.summary.text
        if f.quietOn == true, let from = f.quietFrom, let to = f.quietTo {
            text += " · " + L("quiet hours \(clock(from))–\(clock(to))", "Ruhezeiten \(clock(from))–\(clock(to))")
        }
        return text
    }

    /// What "Reset settings" puts back to the default: sorting, quiet hours, summaries, notification choices, tips.
    /// Keys, the lock, Face ID, hidden names, strict protection, pins, notes and muted projects stay (IDEEN-74 ui 1304).
    static let resetKeys = [ListSort.defaultsKey, QuietHours.onKey, QuietHours.fromKey, QuietHours.toKey, QuietHours.weekendKey,
                            MorningSummary.onKey, MorningSummary.timeKey, EveningSummary.onKey, EveningSummary.timeKey,
                            NoteChoice.failuresOnlyKey, "badgeFailed", SettingsLogic.badgeApprovalsKey, SettingsLogic.badgeOffKey, "showTips"]
    static func reset(_ d: UserDefaults = .standard) { for k in resetKeys { d.removeObject(forKey: k) } }

    /// Nothing saved at all (the first start): one line instead of a page of zeros (IDEEN-74 ui 1302).
    static func nothingSaved(listSaved: Bool, histories: Int, recent: Int, pins: Int, hidden: Int, muted: Int, notes: Int, logs: Int) -> Bool {
        !listSaved && [histories, recent, pins, hidden, muted, notes, logs].allSatisfy { $0 == 0 }
    }
}

extension SettingsFile {
    /// Puts back exactly what `current()` read before an import, for "Undo": fields the earlier state did not have
    /// are removed again (IDEEN-74 ui 1290). Only the fields of the file; keys and protection are never in it.
    func restore(_ d: UserDefaults = .standard) {
        func put(_ value: Any?, _ key: String) { if let value { d.set(value, forKey: key) } else { d.removeObject(forKey: key) } }
        put(pins, Pins.defaultsKey)
        put(mutedProjects, NoteChoice.mutedKey)
        put(projectNotes, ProjectNotes.defaultsKey)
        put(listSort, ListSort.defaultsKey)
        put(failuresOnly, NoteChoice.failuresOnlyKey)
        put(badgeFailed, "badgeFailed")
        put(badgeApprovals, SettingsLogic.badgeApprovalsKey)
        put(quietOn, QuietHours.onKey)
        put(quietFrom, QuietHours.fromKey)
        put(quietTo, QuietHours.toKey)
        put(summaryOn, MorningSummary.onKey)
        put(summaryTime, MorningSummary.timeKey)
        put(showTips, "showTips")
        put(noSpotlight, "noSpotlight")
        put(liveForForeignBuilds, "liveForForeignBuilds")
        put(eveningOn, EveningSummary.onKey)
        put(eveningTime, EveningSummary.timeKey)
        put(undoSeconds, UndoWindow.key)
        put(vibrate.map { !$0 }, Self.hapticsOffKey)
    }
}
