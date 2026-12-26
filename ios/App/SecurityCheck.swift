// Deploy Center for iPhone — The security self-test: device passcode, Face ID, the app lock, strict key protection, the
// age of the keys, the iOS version and signs of a jailbreak, as a traffic light and a list with what to do. The text to
// share (with the IT) holds no project, team or account name and no key. Pure logic: the views hand in the facts.

import Foundation

enum SecurityCheck {
    enum Light: Int, Comparable, Equatable {
        case green, yellow, red
        static func < (a: Light, b: Light) -> Bool { a.rawValue < b.rawValue }
    }

    struct Item: Equatable {
        var id: String
        var light: Light
        var title: String
        var detail: String
    }

    struct Facts: Equatable {
        var passcode: Bool?
        var biometrics: Bool?
        var appLock: Bool
        var strictKeys: Bool
        /// Age in days of each provider's key ("vercel": 40).
        var keyAgeDays: [String: Int] = [:]
        var keyMaxAgeDays = 90
        /// "17.4.1"
        var osVersion: String
        /// The newest major iOS version the app knows of (it does not ask the internet); one behind is fine.
        var newestMajor: Int
        var jailbreak: DeviceIntegrity.Level = .none
        var biometryChanged = false
        /// Keys are there through the Mac link, none typed in here: their age is the Mac's business.
        var keysFromMac = false
    }

    /// The place of an iOS major version in the line of releases: 18 is the one before 26.
    static func release(_ major: Int) -> Int { major >= 26 ? major - 7 : major }

    static func run(_ f: Facts) -> [Item] {
        var out: [Item] = []
        func add(_ id: String, _ l: Light, _ t: (String, String), _ d: (String, String)) { out.append(Item(id: id, light: l, title: L(t.0, t.1), detail: L(d.0, d.1))) }
        switch f.passcode {
        case false?: add("passcode", .red, ("No device passcode", "Kein Gerätecode"), ("Without one nothing protects the keys. Settings › Face ID & Passcode.", "Ohne ihn schützt nichts die Schlüssel. Einstellungen › Face ID & Code."))
        case true?: add("passcode", .green, ("Device passcode set", "Gerätecode gesetzt"), ("The keychain is protected by it.", "Der Schlüsselbund ist damit geschützt."))
        case nil: add("passcode", .yellow, ("Passcode unknown", "Gerätecode unbekannt"), ("The app could not ask iOS.", "Die App konnte iOS nicht fragen."))
        }
        if f.biometryChanged {
            add("biometrics", .yellow, ("Face ID changed", "Face ID geändert"), ("A face or finger was added. The next confirmation stops once and says so.", "Ein Gesicht oder Finger kam hinzu. Die nächste Bestätigung hält einmal an und sagt es."))
        } else if f.biometrics == true {
            add("biometrics", .green, ("Face ID or Touch ID on", "Face ID oder Touch ID an"), ("Deploys are confirmed with it.", "Deploys werden damit bestätigt."))
        } else {
            add("biometrics", .yellow, ("No Face ID or Touch ID", "Kein Face ID oder Touch ID"), ("Deploys are confirmed with the passcode.", "Deploys werden mit dem Code bestätigt."))
        }
        add("lock", f.appLock ? .green : .yellow, f.appLock ? ("App lock on", "App-Sperre an") : ("App lock off", "App-Sperre aus"),
            f.appLock ? ("Face ID when the app opens.", "Face ID beim Öffnen der App.") : ("Anyone with the unlocked phone sees the projects. Settings › Lock the app.", "Wer das entsperrte iPhone hat, sieht die Projekte. Einstellungen › App sperren."))
        add("strict", f.strictKeys ? .green : .yellow, f.strictKeys ? ("Strict key protection on", "Strenger Schlüsselschutz an") : ("Strict key protection off", "Strenger Schlüsselschutz aus"),
            f.strictKeys ? ("Keys entered here are readable only while the device is unlocked.", "Hier eingetragene Schlüssel sind nur bei entsperrtem Gerät lesbar.") : ("Keys are readable after the first unlock (needed for background checks).", "Schlüssel sind nach dem ersten Entsperren lesbar (für Hintergrundprüfungen nötig)."))
        let old = f.keyAgeDays.filter { $0.value > f.keyMaxAgeDays }.keys.sorted()
        if f.keyAgeDays.isEmpty, f.keysFromMac {
            add("keys", .green, ("Keys come from the Mac", "Schlüssel kommen vom Mac"), ("Their age is looked after on the Mac.", "Um ihr Alter kümmert sich der Mac."))
        } else if f.keyAgeDays.isEmpty {
            add("keys", .yellow, ("No keys", "Keine Schlüssel"), ("Add a key in Settings.", "Füge in den Einstellungen einen Schlüssel hinzu."))
        } else if old.isEmpty {
            add("keys", .green, ("Keys younger than \(f.keyMaxAgeDays) days", "Schlüssel jünger als \(f.keyMaxAgeDays) Tage"), ("Oldest: \(f.keyAgeDays.values.max() ?? 0) days.", "Ältester: \(f.keyAgeDays.values.max() ?? 0) Tage."))
        } else {
            add("keys", .yellow, ("Old keys: \(old.joined(separator: ", "))", "Alte Schlüssel: \(old.joined(separator: ", "))"), ("Older than \(f.keyMaxAgeDays) days. Make new ones and replace them.", "Älter als \(f.keyMaxAgeDays) Tage. Neue erstellen und ersetzen."))
        }
        let major = Int(f.osVersion.split(separator: ".").first ?? "") ?? 0
        // iOS 26 came right after iOS 18: count releases, not numbers.
        let behind = release(f.newestMajor) - release(major)
        if major > 0, behind > 1 {
            add("os", .red, ("iOS \(f.osVersion) is old", "iOS \(f.osVersion) ist alt"), ("More than one major version behind; security fixes are missing. Update in Settings › General.", "Mehr als eine Hauptversion zurück; Sicherheitsupdates fehlen. Aktualisieren unter Einstellungen › Allgemein."))
        } else if major > 0, behind == 1 {
            add("os", .yellow, ("iOS \(f.osVersion)", "iOS \(f.osVersion)"), ("One major version behind. Install updates when they come.", "Eine Hauptversion zurück. Updates installieren, wenn sie kommen."))
        } else {
            add("os", .green, ("iOS \(f.osVersion)", "iOS \(f.osVersion)"), ("Current.", "Aktuell."))
        }
        if f.jailbreak == .suspect {
            add("integrity", .red, ("Signs of a jailbreak", "Anzeichen eines Jailbreaks"), ("Other apps may read the keys. Remove the keys or use another device.", "Andere Apps könnten die Schlüssel lesen. Schlüssel entfernen oder ein anderes Gerät nehmen."))
        } else {
            add("integrity", .green, ("No signs of a jailbreak", "Keine Anzeichen eines Jailbreaks"), ("Checked at the start of the app.", "Beim Start der App geprüft."))
        }
        return out
    }

    static func light(_ items: [Item]) -> Light { items.map(\.light).max() ?? .green }

    // MARK: Once after each app update

    /// The lights of the last self-test, by item id, and the app version that made it.
    struct Snapshot: Codable, Equatable {
        var version: String
        var lights: [String: Int]
    }

    static let lastKey = "securityCheckLast"

    /// nil when this version has already looked. Else the snapshot to keep and the items that are worse than at the
    /// last update; the first look and a check that is new in this version are no worsening.
    static func selfTest(_ items: [Item], version: String, last: Snapshot?) -> (keep: Snapshot, worse: [Item])? {
        if last?.version == version { return nil }
        let keep = Snapshot(version: version, lights: Dictionary(items.map { ($0.id, $0.light.rawValue) }, uniquingKeysWith: max))
        return (keep, items.filter { i in last?.lights[i.id].map { i.light.rawValue > $0 } ?? false })
    }

    static func worseText(_ worse: [Item]) -> String {
        let what = worse.map(\.title).joined(separator: ", ")
        return L("Since the last update the security check is worse: \(what). See Settings › Security check.",
                 "Seit dem letzten Update ist der Sicherheits-Check schlechter: \(what). Siehe Einstellungen › Sicherheits-Check.")
    }

    /// The text to send to the IT: the lights and titles, never a name or a key.
    static func shareText(_ items: [Item], appVersion: String, now: Date) -> String {
        let mark: [Light: String] = [.green: "OK  ", .yellow: "WARN", .red: "FAIL"]
        let day = ISO8601DateFormatter.string(from: now, timeZone: TimeZone(identifier: "UTC")!, formatOptions: [.withFullDate])
        return ([L("Deploy Center security check, \(day), app \(appVersion)", "Deploy Center Sicherheits-Check, \(day), App \(appVersion)")]
                + items.map { "\(mark[$0.light] ?? "") \($0.title)" }).joined(separator: "\n")
    }
}
