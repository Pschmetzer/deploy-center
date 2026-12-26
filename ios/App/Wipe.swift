// Deploy Center for iPhone — "Hand the device back" (ideas 74 A61): everything the app keeps on this iPhone, so one tap
// with Face ID deletes all of it. Settings go as a whole (the app's UserDefaults domain, and each suite in `suites`), so a
// setting added later cannot be forgotten; ios/Tests/check-wipe.py fails when the app opens a suite this list does not
// name. Keys are named one by one: the keychain has no "delete all of this app" that also covers the shared group.
// Pure: the plan and its text; the view deletes.

import Foundation

enum Wipe {
    /// UserDefaults suites besides the standard one (none today; the widgets read a file in the App Group).
    static let suites: [String] = []
    /// Settings the app does not own: the MDM writes them, and the MDM takes them away.
    static let notOurs: Set<String> = ["com.apple.configuration.managed", "com.apple.feedback.managed"]
    /// Keychain names of the first app's keys and the admin PIN; accounts add "<provider>.<id>" (Accounts.keyName).
    static let legacyKeys = ["vercel", "vercelTeam", "render", "github", "adminPin"]
    /// What the person typed or chose, by the names the code gives the settings: "Remove all keys" keeps these
    /// (PhoneStore.wipeTraces; ios/Tests/check-wipe.py checks it), "Hand the device back" deletes them with the domain.
    static let ownData = ["ProjectNotes.defaultsKey", "Pins.defaultsKey", "Tenants.labelsKey", "Tenants.sensitiveKey", "IncidentStore.key",
                          "IncidentStore.remindedKey", "WeeklyReport.profileHistoryKey", "Self.approvalsOnlyMineKey", "Self.approvalsMyClientsKey",
                          "NoteChoice.mutedKey", "Snooze.defaultsKey"]
    /// Files in Application Support and Caches, and the snapshot in the App Group.
    static let files = ["last-projects.json", "failed-logs.json", "crash-reports.json", DeploySnapshot.fileName, ApprovalCount.fileName]

    struct Plan: Equatable {
        var keychain: [String]
        /// The settings that are there now and go with the domain (the MDM's stay).
        var defaults: [String]
        var suites: [String]
        var files: [String]
    }

    /// What "Hand the device back" deletes: every key of every account and of the first app, the whole settings domain
    /// (<present> lists its keys now, for the count) and the files. The audit log goes too, after its export was offered.
    static func plan(accounts: [Account], present: [String]) -> Plan {
        Plan(keychain: legacyKeys + accounts.map(Accounts.keyName), defaults: present.filter { !notOurs.contains($0) }.sorted(),
             suites: suites, files: files)
    }

    /// Said afterwards (Art. 17): what went, and what did not.
    static func report(_ p: Plan, auditKept: Bool, keysFailed: Int) -> String {
        var out = L("Deleted from this iPhone: \(p.keychain.count - keysFailed) keychain entries, \(p.defaults.count) settings, the saved list, histories, logs and notes.",
                    "Von diesem iPhone gelöscht: \(p.keychain.count - keysFailed) Schlüsselbund-Einträge, \(p.defaults.count) Einstellungen, die gespeicherte Liste, Verläufe, Logs und Notizen.")
        if keysFailed > 0 {
            out += " " + L("\(keysFailed) keychain entries could not be deleted: try again.", "\(keysFailed) Schlüsselbund-Einträge ließen sich nicht löschen: noch einmal versuchen.")
        }
        out += " " + (auditKept ? L("The audit log stays: your organization locks it.", "Das Audit-Log bleibt: deine Organisation sperrt es.")
                                : L("The audit log is deleted too.", "Auch das Audit-Log ist gelöscht."))
        return out + " " + L("Keys on the providers stay valid: revoke them there.", "Schlüssel bei den Anbietern bleiben gültig: dort widerrufen.")
    }

    /// The text of the confirmation, so the person knows what goes.
    static func summary(_ p: Plan) -> String {
        L("This deletes \(p.keychain.count) keychain entries, \(p.defaults.count) settings and \(p.files.count) files from this iPhone. Keys on the providers stay valid: revoke them there.",
          "Das löscht \(p.keychain.count) Schlüsselbund-Einträge, \(p.defaults.count) Einstellungen und \(p.files.count) Dateien von diesem iPhone. Schlüssel bei den Anbietern bleiben gültig: dort widerrufen.")
    }
}
