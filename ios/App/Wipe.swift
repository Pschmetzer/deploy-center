// Deploy Center for iPhone — "Hand the device back" (ideas 74 A61): everything the app keeps on this iPhone, so one tap
// with Face ID deletes all of it. ios/Tests/check-wipe.py reads the Swift sources and fails when a settings key is used
// that this list does not name, so a new setting cannot be forgotten. Pure: the list and the plan; the view deletes.

import Foundation

enum Wipe {
    /// Every UserDefaults key the app writes (app and widgets).
    static let defaults: [String] = [
        "backgroundLastRun", "badgeFailed", "biometricsOnly", "causeMemo", "collapsedRepos", "demo", "demoTourDone",
        "eveningOn", "eveningTime", "failureReminded", "feedNoted", "focusFailuresOnlySince", "followedRuns",
        "githubLimitUntil", "groupByRepo", "hapticsOff", "historyCache.v1", "ignoreLink", "ignoreMacLink",
        "keyHealth.limits", "keyRefusedNotedOn", "lastChangeAt", "lastSeenAt", "listSort", "liveForForeignBuilds",
        "lockGraceMinutes", "lockOnOpen", "maskNames", "noSpotlight", "noteInbox", "notesAskDeclined", "notesMutedUntil",
        "notify", "notifyFailuresOnly", "notifyMutedProjects", "onlyChanged", "pinnedProjects", "projectNotes",
        "projectNotesAt", "providerLoadedAt", "queueNoted", "quietFrom", "quietOn", "quietTo", "quietWeekend",
        "recentSearches", "remoteFavs", "remoteLog", "remoteShellHistory", "rowDensity", "setupPending", "showTips",
        "snoozedProjects", "staleNoted", "strictKeys", "summaryOn", "summaryTime", "undoSeconds", "usedQRCodes",
        "whatsNewSeen", "widgetReloadAt", "accounts.v1", "roleLocal", "adminPin.tries", "adminPin.lockedUntil",
        "shift.endsAt", "workHours", "autoHintDismissedCount", "autopilotCollapsed", "demoTourLog", "demoTourOpened",
        "healthSeenOutages", "healthTrend", "insightsTipHidden", "keyHealth.reminderAt", "liveSectionCollapsed",
        "pullsHideBots", "pullsOrder", "setupLaterNoted", "showHealthCard", "todayCardDark",
    ]
    /// Keys that start with these (one per key or account).
    static let prefixes = ["keySavedAt.", "accountUsed.", "accountCache."]
    /// Names that look like settings keys but are not, or that are not the app's to delete.
    static let notOurs: [String: String] = [
        "com.apple.configuration.managed": "written by the MDM, not by the app",
        "com.apple.feedback.managed": "the MDM's feedback channel; cleared by the MDM",
        "key.added": "an audit log event name", "key.checked": "an audit log event name", "key.removed": "an audit log event name",
    ]
    /// Keychain names of the first app's keys; accounts add "<provider>.<id>" (Accounts.keyName).
    static let legacyKeys = ["vercel", "vercelTeam", "render", "github", "adminPin"]
    /// Files in Application Support and Caches.
    static let files = ["last-projects.json", "failed-logs.json"]

    struct Plan: Equatable {
        var keychain: [String]
        var defaults: [String]
        var files: [String]
    }

    /// What "Hand the device back" deletes: every key of every account and of the first app, every setting the app wrote
    /// (and those with a known prefix among <present>), and the files. The audit log goes too, after its export was offered.
    static func plan(accounts: [Account], present: [String]) -> Plan {
        let keys = legacyKeys + accounts.map(Accounts.keyName)
        let extra = present.filter { k in prefixes.contains { k.hasPrefix($0) } }
        return Plan(keychain: keys, defaults: (defaults + extra.sorted()), files: files)
    }

    /// The text of the confirmation, so the person knows what goes.
    static func summary(_ p: Plan) -> String {
        L("This deletes \(p.keychain.count) keychain entries, \(p.defaults.count) settings and \(p.files.count) files from this iPhone. Keys on the providers stay valid: revoke them there.",
          "Das löscht \(p.keychain.count) Schlüsselbund-Einträge, \(p.defaults.count) Einstellungen und \(p.files.count) Dateien von diesem iPhone. Schlüssel bei den Anbietern bleiben gültig: dort widerrufen.")
    }
}
