// Deploy Center for iPhone — "What does the app know about me?" (IDEEN-74 J749, J763, J781): every kind of data this
// app keeps on the phone, whether it can name a person, where it lies and how it goes. docs/IPHONE-DATA.md has the same
// rows with every key; scripts/check-device-data.py holds the files here against the code, scripts/check-privacy-page.py
// the kinds against the privacy pages. Pure: ios/Tests checks it.

import Foundation

enum DataInventory {
    struct Kind: Equatable {
        var id: String
        var en: String
        var de: String
        /// Can it name or point at a person (a login, an author, a name in a commit text)?
        var personal: Bool
        /// Where it lies: a file in Application Support or the App Group, the keychain, or the app preferences.
        var place: String
        /// The privacy pages' words for it (site/privacy.html and site/datenschutz.html must name it; check-privacy-page.py).
        var pageWord: String
        var pageWordDE: String
    }

    /// The files the app writes; a new one must be added here and to docs/IPHONE-DATA.md.
    static let files = ["last-projects.json", "history-cache.json", "failed-logs.json", "crash-reports.json", "snapshot.json", "approvals.json"]

    static let kinds: [Kind] = [
        Kind(id: "keys", en: "Your API keys (Vercel, Render, GitHub)", de: "Deine API-Schlüssel (Vercel, Render, GitHub)",
             personal: false, place: "keychain (this device only)", pageWord: "keychain", pageWordDE: "Schlüsselbund"),
        Kind(id: "projects", en: "Project list with states and the last commit (author, message)", de: "Projektliste mit Status und letztem Commit (Autor, Nachricht)",
             personal: true, place: "last-projects.json", pageWord: "project", pageWordDE: "Projekt"),
        Kind(id: "history", en: "Deploy history per project (no log text)", de: "Deploy-Verlauf je Projekt (ohne Log-Text)",
             personal: true, place: "history-cache.json", pageWord: "history", pageWordDE: "Verlauf"),
        Kind(id: "logs", en: "The last failed build logs, masked", de: "Die letzten fehlgeschlagenen Build-Logs, maskiert",
             personal: true, place: "failed-logs.json", pageWord: "log", pageWordDE: "Log"),
        Kind(id: "crashes", en: "Crash and hang reports of this app, from iOS", de: "Absturz- und Hänger-Berichte dieser App, von iOS",
             personal: false, place: "crash-reports.json", pageWord: "crash", pageWordDE: "Absturz"),
        Kind(id: "widget", en: "Widget snapshot (names and states) and the number of approvals waiting for you", de: "Widget-Schnappschuss (Namen und Status) und die Zahl der Freigaben, die auf dich warten",
             personal: false, place: "snapshot.json, approvals.json (App Group)", pageWord: "widget", pageWordDE: "Widget"),
        Kind(id: "notes", en: "Notification history and your notes per project", de: "Mitteilungsverlauf und deine Notizen je Projekt",
             personal: true, place: "app preferences", pageWord: "notification", pageWordDE: "Mitteilung"),
        Kind(id: "settings", en: "Your settings (lock, notifications, list)", de: "Deine Einstellungen (Sperre, Mitteilungen, Liste)",
             personal: false, place: "app preferences", pageWord: "setting", pageWordDE: "Einstellung"),
        Kind(id: "managed", en: "Settings your company set (MDM)", de: "Einstellungen deiner Firma (MDM)",
             personal: false, place: "app preferences, set by iOS", pageWord: "MDM", pageWordDE: "MDM"),
    ]

    /// The answer to "what do you keep about me" as text to read or share (Art. 15 GDPR): each kind with the number of
    /// entries kept now (<counts> by kind id; a kind without a count is listed without one). No content, only what and how many.
    static func report(counts: [String: Int], german: Bool) -> String {
        var lines = [german ? "Daten dieser App auf diesem iPhone:" : "Data of this app on this iPhone:"]
        for k in kinds {
            let n = counts[k.id].map { " — \($0)" } ?? ""
            let p = k.personal ? (german ? " (kann Personen nennen)" : " (can name people)") : ""
            lines.append("• \(german ? k.de : k.en)\(n)\(p) · \(k.place)")
        }
        lines.append(german ? "Nichts davon geht an Deploy Center; Anfragen gehen nur an Vercel, Render und GitHub."
                            : "None of it goes to Deploy Center; requests go only to Vercel, Render and GitHub.")
        return lines.joined(separator: "\n")
    }

    /// The privacy short info shown once at the first start (K766/767): one place for the text, English and German.
    static var shortInfo: String {
        L("Stays on this device: keys in the keychain, lists and notes in the app. Requests go only to Vercel, Render and GitHub; no tracking.",
          "Bleibt auf diesem Gerät: Schlüssel im Schlüsselbund, Listen und Notizen in der App. Anfragen gehen nur an Vercel, Render und GitHub; kein Tracking.")
    }

    /// What "Remove all keys from this device" took away, as one sentence (Art. 17, J750): counts by kind, none with 0.
    static func deletedText(counts: [String: Int], german: Bool) -> String {
        let names: [(String, String, String)] = [("keys", "keys", "Schlüssel"), ("history", "deploy histories", "Deploy-Verläufe"),
                                                 ("logs", "build logs", "Build-Logs"), ("notes", "notes", "Notizen"),
                                                 ("inbox", "notifications", "Mitteilungen")]
        let parts = names.compactMap { k, en, de in (counts[k] ?? 0) > 0 ? "\(counts[k] ?? 0) \(german ? de : en)" : nil }
        if parts.isEmpty { return german ? "Entfernt. Es war nichts gespeichert." : "Removed. Nothing was stored." }
        return (german ? "Entfernt: " : "Removed: ") + parts.joined(separator: ", ") + (german ? ". Einstellungen bleiben." : ". Settings stay.")
    }
}
