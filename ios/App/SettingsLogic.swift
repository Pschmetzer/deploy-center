// Deploy Center for iPhone — The logic behind the settings page (IDEEN-74 ui, part C): test results, key problems,
// times without a day, the background warning. Foundation only: ios/test.sh compiles it, SettingsView shows it.

import Foundation

/// The answer of "Test the keys" for one host: a structure, so the page can show a symbol and a color with it.
struct KeyTestResult: Equatable, Identifiable {
    var host: String          // "Vercel", "Render", "GitHub"; empty for a line about all of them
    var ok: Bool
    var text: String
    var at: Date
    /// Where a new key is made, for a refused one.
    var fixURL: URL? = nil
    var id: String { host + text }

    /// "Vercel: Signed in as …"; a line about all hosts has no prefix.
    var line: String { host.isEmpty ? text : host + ": " + text }

    /// Three times "No connection to the internet." say less than one line (IDEEN-74 ui 1090).
    static func merged(_ all: [KeyTestResult], offline: String = L("No connection to the internet.", "Keine Verbindung zum Internet.")) -> [KeyTestResult] {
        guard all.count > 1, all.allSatisfy({ !$0.ok && $0.text == offline }), let first = all.first else { return all }
        return [KeyTestResult(host: "", ok: false, text: L("Offline: nothing tested. Try again with a connection.",
                                                           "Offline: nichts getestet. Versuch es mit Verbindung noch einmal."), at: first.at)]
    }
}

enum SettingsLogic {
    /// The page where each host makes a new key (IDEEN-74 ui 1078, 1220).
    static func tokenPage(_ host: String) -> URL? {
        switch host {
        case "Vercel": URL(string: "https://vercel.com/account/tokens")
        case "Render": URL(string: "https://dashboard.render.com/u/settings#api-keys")
        case "GitHub": URL(string: "https://github.com/settings/personal-access-tokens/new")
        default: nil
        }
    }

    /// A failed test in words: a refused key says what to do next, an unknown team says which field (IDEEN-74 ui 1220, 1244).
    static func testError(_ error: Error, teamLookup: Bool = false) -> String {
        if let e = error as? APIError, !e.rateLimited {
            if teamLookup && (e.status == 403 || e.status == 404) {
                return L("Team not found. Check the team id (starts with team_).", "Team nicht gefunden. Prüfe die Team-ID (beginnt mit team_).")
            }
            if e.status == 401 || e.status == 403 {
                return L("Key refused: expired or revoked? Create a new one.", "Schlüssel abgelehnt: abgelaufen oder widerrufen? Erstelle einen neuen.")
            }
        }
        return explain(error)
    }
    /// A refused key: the result gets a link to the host's token page.
    static func isRefused(_ error: Error) -> Bool { (error as? APIError)?.isAuth ?? false }

    /// The shape problems of all changed fields at once, "Vercel token: …" (IDEEN-74 ui 1196).
    struct Field { var name: String; var value: String; var team = false; var render = false }
    static func problems(_ fields: [Field]) -> [(name: String, why: String)] {
        fields.compactMap { f in
            let why = f.team ? TokenShape.teamProblem(f.value) : TokenShape.problem(f.value, render: f.render)
            return why.map { (f.name, $0) }
        }
    }
    /// The alert's title names the field when there is one (IDEEN-74 ui 1194).
    static func problemTitle(_ names: [String]) -> String {
        names.count == 1 ? L("The \(names[0]) looks wrong", "\(names[0]) sieht falsch aus") : L("These keys look wrong", "Diese Schlüssel sehen falsch aus")
    }
    static func problemMessage(_ all: [(name: String, why: String)]) -> String {
        all.count == 1 ? all[0].why : all.map { "\($0.name): \($0.why)" }.joined(separator: "\n")
    }

    // MARK: Times of the day without a day (IDEEN-74 ui 1247)

    /// A fixed day in UTC: no daylight saving change, so 02:30 always exists.
    static let clockZone = TimeZone(identifier: "UTC")!
    private static var clockCalendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = clockZone; return c }
    static func clockDate(minutes: Int) -> Date {
        let m = min(max(minutes, 0), 1439)
        return Date(timeIntervalSinceReferenceDate: TimeInterval(m * 60))    // 2001-01-01 00:00 UTC plus the minutes
    }
    static func minutes(of date: Date) -> Int {
        let c = clockCalendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// "Same time: no quiet hours"; "(until the next morning)" past midnight (IDEEN-74 ui 1150).
    static func quietNote(from: Int, to: Int) -> String? {
        if QuietHours.isEmpty(from: from, to: to) { return L("Same time: no quiet hours.", "Gleiche Zeit: keine Ruhezeit.") }
        if QuietHours.crossesMidnight(from: from, to: to) { return L("(until the next morning)", "(bis zum nächsten Morgen)") }
        return nil
    }
    /// A summary due in quiet hours never comes (IDEEN-74 ui 1155).
    static func summaryInQuiet(_ minute: Int, quietOn: Bool, from: Int, to: Int) -> Bool {
        !SummaryRules.allowed(minute: minute, quietOn: quietOn, from: from, to: to)
    }

    /// "until today, 17:00", "until tomorrow, 08:00", else the date (IDEEN-74 ui 1136).
    static func mutedText(_ until: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = appLocale) -> String {
        let time = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(until, inSameDayAs: now) { return L("today, \(time)", "heute, \(time)") }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(until, inSameDayAs: t) { return L("tomorrow, \(time)", "morgen, \(time)") }
        return until.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    /// Exactly the cause that holds, not both in one sentence (IDEEN-74 ui 1143).
    enum BackgroundCause: Equatable { case refreshOff, lowPower }
    static func backgroundCause(refreshAvailable: Bool, lowPower: Bool) -> BackgroundCause? {
        !refreshAvailable ? .refreshOff : lowPower ? .lowPower : nil
    }
    static func backgroundText(_ c: BackgroundCause) -> String {
        switch c {
        case .refreshOff: L("Background App Refresh is off for Deploy Center: no checks run in the background.",
                            "Hintergrundaktualisierung ist für Deploy Center aus: Im Hintergrund wird nichts geprüft.")
        case .lowPower: L("Low Power Mode is on: iOS runs no checks in the background until it is off.",
                          "Der Stromsparmodus ist an: iOS prüft im Hintergrund nichts, bis er aus ist.")
        }
    }

    /// The Live Activity's last error stays for a day, then it is old news (IDEEN-74 ui 1166).
    static let liveErrorDays: TimeInterval = 24 * 3600
    static func liveErrorShown(at: Date?, dismissed: Bool, now: Date = Date()) -> Bool {
        guard let at, !dismissed else { return false }
        return now.timeIntervalSince(at) < liveErrorDays
    }

    /// The Vercel answer on separate lines instead of " · ", so a long team name wraps (IDEEN-74 ui 1243).
    static func lines(_ text: String) -> String { text.replacingOccurrences(of: " · ", with: "\n") }

    /// The badge setting as one value: waiting PRs, failed projects, open approvals or none (IDEEN-74 ui 1134).
    enum Badge: Int, CaseIterable { case waiting, failed, approvals, none }
    static let badgeOffKey = "badgeOff"
    static let badgeApprovalsKey = "badgeApprovals"
    static func badge(failed: Bool, off: Bool, approvals: Bool = false) -> Badge { off ? .none : approvals ? .approvals : failed ? .failed : .waiting }
}

/// The parts of the settings page: jump targets for hints elsewhere and for the search (IDEEN-74 ui 1210, 1211).
enum SettingsSection: String, CaseIterable, Hashable {
    case mac, keys, protection, demo, notifications, quiet, live, help, language, remove, about

    var title: String {
        switch self {
        case .mac: L("Mac app", "Mac-App")
        case .keys: L("Keys", "Schlüssel")
        case .protection: L("Protection", "Schutz")
        case .demo: L("Demo", "Demo")
        case .notifications: L("Notifications", "Mitteilungen")
        case .quiet: L("Quiet hours and summaries", "Ruhezeiten und Berichte")
        case .live: L("Live Activities", "Live-Aktivitäten")
        case .help: L("Help and data", "Hilfe und Daten")
        case .language: L("Language", "Sprache")
        case .remove: L("Remove keys", "Schlüssel entfernen")
        case .about: L("About", "Über")
        }
    }
    /// Words a search finds the part by, in both languages: whoever looks for "Ruhezeit" in English finds it too.
    var words: [String] {
        switch self {
        case .mac: ["mac", "connect", "verbinden", "qr", "icloud"]
        case .keys: ["key", "token", "schlüssel", "vercel", "render", "github", "team", "test"]
        case .protection: ["lock", "sperre", "sperren", "face id", "touch id", "code", "passcode", "names", "namen", "verbergen", "hide",
                           "strict", "streng", "undo", "bedenkzeit", "vibrate", "vibrieren", "haptic", "spotlight"]
        case .demo: ["demo", "made-up", "erfunden"]
        case .notifications: ["notification", "mitteilung", "notify", "melden", "badge", "kennzeichen", "mute", "stumm", "background", "hintergrund"]
        case .quiet: ["quiet", "ruhe", "ruhezeit", "summary", "bericht", "morning", "morgen", "evening", "abend", "weekend", "wochenende", "history", "verlauf"]
        case .live: ["live", "activity", "aktivität", "dynamic island", "push"]
        case .help: ["tips", "tipps", "setup", "einrichtung", "keyboard", "tastatur", "shortcut", "kürzel", "limit", "remote", "fernsteuern",
                     "data", "daten", "cache", "zwischenspeicher", "export", "import", "insights", "einblicke"]
        case .language: ["language", "sprache", "deutsch", "english"]
        case .remove: ["remove", "entfernen", "delete", "löschen"]
        case .about: ["privacy", "datenschutz", "help", "hilfe", "website", "version", "report", "fehler", "license", "lizenz"]
        }
    }
    /// The parts a search finds: by title or by one of the words, ignoring case and accents.
    static func matching(_ query: String) -> [SettingsSection] {
        let q = query.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard !q.isEmpty else { return [] }
        func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        return allCases.filter { s in fold(s.title).contains(q) || s.words.contains { fold($0).contains(q) || q.contains(fold($0)) && $0.count > 3 } }
    }
}
