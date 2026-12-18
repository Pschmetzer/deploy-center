// Deploy Center for iPhone — Removing everything from this phone (own file: PhoneStore.swift stays under the size limit).

import Foundation
import UIKit
import UserNotifications
import WidgetKit

extension PhoneStore {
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
}
