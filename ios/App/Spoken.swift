// Deploy Center for iPhone — The sentences Siri and Shortcuts say about the last state read.
// Pure: no UIKit, no AppIntents, so ios/test.sh compiles and checks it on a Mac.

import Foundation

enum Spoken {
    /// A commit SHA for VoiceOver and Siri: the first `length` characters one by one ("a 1 b 2 c 3 d"), so it is not
    /// read as a word or a big number. With `digitWords` the digits are said as words ("a one b two").
    static func sha(_ sha: String, length: Int = 7, digitWords: Bool = false) -> String {
        let words = [L("zero", "null"), L("one", "eins"), L("two", "zwei"), L("three", "drei"), L("four", "vier"),
                     L("five", "fünf"), L("six", "sechs"), L("seven", "sieben"), L("eight", "acht"), L("nine", "neun")]
        return sha.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max(length, 0)).map { c -> String in
            if digitWords, let n = c.wholeNumberValue, (0...9).contains(n) { return words[n] }
            return String(c).lowercased()
        }.joined(separator: " ")
    }
    /// One answer for "what waits": PRs and projects waiting, failures by name, and how old the state is.
    static func waiting(_ projects: [PhoneProject], at: Date?, now: Date = Date(), hideNames: Bool = false, unread: Set<ProviderKind> = []) -> String {
        // The same rule and count as the app and the widgets (PhoneStore.waitingPRs).
        let waiting = projects.waitingOnly, failed = projects.filter(\.failed)
        let prs = projects.waitingPRCount
        let note = projects.unreadNote(unread)
        var out = waiting.isEmpty ? note ?? L("Nothing waits.", "Nichts wartet.")
            : L("\(plural(prs, ("PR", "PR"), ("PRs", "PRs"))) waiting in \(plural(waiting.count, ("project", "Projekt"), ("projects", "Projekten"))).",
                "\(plural(prs, ("PR", "PR"), ("PRs", "PRs"))) \(prs == 1 ? "wartet" : "warten") in \(plural(waiting.count, ("project", "Projekt"), ("projects", "Projekten"))).")
        if !waiting.isEmpty, let note { out += " " + note }
        if !failed.isEmpty { out += " " + failures(failed, hideNames: hideNames) }
        return out + age(at, now: now)
    }
    /// With "Lock the app" on, Siri and Shortcuts say numbers only: the names are behind the app lock.
    static func failures(_ failed: [PhoneProject], hideNames: Bool = false, unread: Set<ProviderKind> = []) -> String {
        // A host without rows: what was found there is unknown, never "nothing failed".
        if !unread.isEmpty, let note = failed.unreadNote(unread) { return failed.isEmpty ? note : failures(failed, hideNames: hideNames) + " " + note }
        if hideNames, !failed.isEmpty {
            return L("\(plural(failed.count, ("project", "Projekt"), ("projects", "Projekte"))) failed. Open the app for the names.",
                     "\(plural(failed.count, ("project", "Projekt"), ("projects", "Projekte"))) \(failed.count == 1 ? "ist" : "sind") fehlgeschlagen. Die Namen zeigt die App.")
        }
        let names = failed.prefix(5).map(\.name).joined(separator: ", ") + (failed.count > 5 ? L(" and \(failed.count - 5) more", " und \(failed.count - 5) weitere") : "")
        return failed.isEmpty ? L("Nothing failed.", "Nichts ist fehlgeschlagen.")
            : L("Failed: \(names).", "Fehlgeschlagen: \(names).")
    }
    /// The hosts that the written widget snapshot says were not read and have no rows (PhoneStore.makeSnapshot).
    static func unreadHosts(_ s: DeploySnapshot?) -> Set<ProviderKind> {
        guard let s, !s.demo else { return [] }
        return Set((s.unread ?? []).compactMap(ProviderKind.init(rawValue:)))
    }
    /// " Deploys are closed: <reason>. On call: <name>." from the Mac's phone feed (IDEEN-73 146), to follow an answer.
    /// Empty when there is no feed, it is older than a day, or it says neither; the on-call name stays out when names are hidden.
    static func feedNotes(_ f: PhoneFeed?, now: Date = Date(), hideNames: Bool = false) -> String {
        guard let f, f.fresh(now: now) else { return "" }
        var out = ""
        if f.closed(at: now) == true {
            let reason = f.freeze?.reason.flatMap { $0.isEmpty ? nil : $0 }
            out += " " + (reason.map { L("Deploys are closed: \($0).", "Deploys sind gesperrt: \($0).") } ?? L("Deploys are closed.", "Deploys sind gesperrt."))
        }
        if f.readonly?.on == true { out += " " + L("The Mac is in observer mode.", "Der Mac ist im Beobachter-Modus.") }
        if !hideNames, let n = f.oncall?.name, !n.isEmpty { out += " " + L("On call: \(n).", "Bereitschaft: \(n).") }
        return out
    }
    /// "Is there a freeze?" from the Mac's feed; an old or missing feed says it does not know.
    static func freeze(_ f: PhoneFeed?, now: Date = Date()) -> String {
        guard let f, f.fresh(now: now), let closed = f.closed(at: now) else {
            return L("Not known: there is no current news from the Mac.", "Nicht bekannt: vom Mac gibt es nichts Aktuelles.")
        }
        guard closed else { return L("No freeze: deploys are open right now.", "Kein Freeze: Deploys sind gerade offen.") }
        let reason = f.freeze?.reason.flatMap { $0.isEmpty ? nil : $0 }
        return reason.map { L("Yes, deploys are closed: \($0).", "Ja, Deploys sind gesperrt: \($0).") } ?? L("Yes, deploys are closed.", "Ja, Deploys sind gesperrt.")
    }
    /// "Who is on call?"; with hidden names only that somebody is.
    static func onCall(_ f: PhoneFeed?, now: Date = Date(), hideNames: Bool = false) -> String {
        guard let f, f.fresh(now: now) else { return L("Not known: there is no current news from the Mac.", "Nicht bekannt: vom Mac gibt es nichts Aktuelles.") }
        guard let n = f.oncall?.name, !n.isEmpty else { return L("The Mac names nobody on call.", "Der Mac nennt niemanden in Bereitschaft.") }
        return hideNames ? L("Somebody is on call. Open the app for the name.", "Jemand hat Bereitschaft. Den Namen zeigt die App.") : L("On call: \(n).", "Bereitschaft: \(n).")
    }
    /// "How many deploys today?"; nil count when the feed is not of today.
    static func deploysToday(_ f: PhoneFeed?, now: Date = Date(), timeZone: TimeZone = .current) -> (total: Int?, text: String) {
        guard let t = f?.today(at: now, timeZone: timeZone) else {
            return (nil, L("Not known: the Mac has not counted today.", "Nicht bekannt: Der Mac hat heute noch nicht gezählt."))
        }
        let n = plural(t.total, ("deploy", "Deploy"), ("deploys", "Deploys"))
        return (t.total, L("\(n) today, \(t.failed) failed.", "Heute \(n), \(t.failed) fehlgeschlagen."))
    }
    /// "What does it cost this month?": the budget's spending of the month, else the last 30 days. Nil: not known.
    static func monthCost(_ f: PhoneFeed?, now: Date = Date(), locale: Locale = .current) -> (usd: Double?, text: String) {
        if let f, f.fresh(now: now) {
            if let v = f.budget?.spentUsd {
                let m = CostLogic.money(v, currency: f.costs?.currency, locale: locale)
                return (v, L("Spent this month: \(m).", "Diesen Monat ausgegeben: \(m)."))
            }
            if let v = f.costs?.days30?.usd {
                let m = CostLogic.money(v, currency: f.costs?.currency, locale: locale)
                return (v, L("Builds of the last 30 days: \(m).", "Builds der letzten 30 Tage: \(m)."))
            }
        }
        return (nil, L("Not known: the Mac has no current figure.", "Nicht bekannt: Der Mac hat keine aktuelle Zahl."))
    }
    /// The answer of "Check all accounts": who refused the key, who did not answer.
    static func accounts(refused: [String], silent: [String]) -> String {
        if refused.isEmpty && silent.isEmpty { return L("Every key answers.", "Alle Schlüssel antworten.") }
        var out: [String] = []
        if !refused.isEmpty { out.append(L("Key refused: \(refused.joined(separator: ", ")).", "Schlüssel abgelehnt: \(refused.joined(separator: ", ")).")) }
        if !silent.isEmpty { out.append(L("No answer: \(silent.joined(separator: ", ")).", "Keine Antwort: \(silent.joined(separator: ", ")).")) }
        return out.joined(separator: " ")
    }
    /// " Likely cause: …" for the first failed project; nothing when none is known or names are hidden.
    static func cause(_ text: String?, hideNames: Bool) -> String {
        guard !hideNames, let t = text, !t.isEmpty else { return "" }
        return " " + L("Likely cause: \(t)", "Wahrscheinliche Ursache: \(t)")
    }
    /// " Deploys are locked: Freeze until Monday." Why the deploy gate would refuse right now, to follow an answer.
    /// A running freeze is named with its end (<freeze>), otherwise the first reason; further ones are only counted.
    /// The freeze's own note is free text from the team or the organization, so it stays out when names are hidden.
    static func locked(_ reasons: [Policy.Reason], freeze: Freeze.Span?, now: Date = Date(), calendar: Calendar = .current, hideNames: Bool = false) -> String {
        let frozen = reasons.contains { $0.code == "freeze.active" } ? freeze : nil
        guard let first = frozen != nil ? reasons.first(where: { $0.code == "freeze.active" }) : reasons.first else { return "" }
        var why = first.text
        if let f = frozen {
            let note = hideNames ? "" : f.reason.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
            why = "Freeze \(until(f.end, now: now, calendar: calendar))\(note)."   // "Freeze" is the word in both languages
        }
        var out = " " + L("Deploys are locked: \(why)", "Deploys sind gesperrt: \(why)")
        let more = reasons.count - 1
        if more > 0 {
            out += " " + L("The app shows \(plural(more, ("more reason", "weiteren Grund"), ("more reasons", "weitere Gründe"))).",
                           "Die App zeigt \(plural(more, ("more reason", "weiteren Grund"), ("more reasons", "weitere Gründe"))).")
        }
        return out
    }
    /// The end of a freeze as one says it: "until Monday", "until tomorrow, 08:00", "until January 12".
    /// Midnight needs no time ("until Monday" is free from Monday on).
    static func until(_ end: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if end.timeIntervalSince(now) > 366 * 86400 { return L("until further notice", "bis auf Weiteres") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: end)).day ?? 0
        let f = DateFormatter()
        f.locale = Locale(identifier: L("en_US", "de_DE")); f.timeZone = calendar.timeZone; f.calendar = calendar
        func said(_ template: String) -> String { f.setLocalizedDateFormatFromTemplate(template); return f.string(from: end) }
        let day = days <= 0 ? L("today", "heute") : days == 1 ? L("tomorrow", "morgen") : said(days < 7 ? "EEEE" : "d MMMM")
        let t = calendar.dateComponents([.hour, .minute], from: end)
        if t.hour == 0 && t.minute == 0 { return L("until \(day)", "bis \(day)") }
        let time = String(format: "%02d:%02d", t.hour ?? 0, t.minute ?? 0)
        return L("until \(day), \(time)", "bis \(day), \(time) Uhr")
    }
    /// The projects whose live version went live today, newest first.
    static func liveToday(_ projects: [PhoneProject], now: Date = Date(), calendar: Calendar = .current, hideNames: Bool = false) -> String {
        let live = projects.filter { p in p.liveAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }
            .sorted { ($0.liveAt ?? .distantPast) > ($1.liveAt ?? .distantPast) }
        if live.isEmpty { return L("Nothing went live today.", "Heute ging nichts live.") }
        if hideNames {
            return L("\(plural(live.count, ("project", "Projekt"), ("projects", "Projekte"))) live today.",
                     "\(plural(live.count, ("project", "Projekt"), ("projects", "Projekte"))) heute live.")
        }
        let names = live.prefix(5).map(\.name).joined(separator: ", ") + (live.count > 5 ? L(" and \(live.count - 5) more", " und \(live.count - 5) weitere") : "")
        return L("Live today: \(names).", "Heute live: \(names).")
    }
    /// "Is <project> live?": `live` is the value a Shortcut gets (the app's own "live" group, so nothing newer waits).
    /// Nil: not known from what was read, and `text` says so.
    static func isLive(_ p: PhoneProject, hideNames: Bool = false) -> (live: Bool?, text: String) {
        let n = hideNames ? L("The project", "Das Projekt") : p.name
        if p.paused { return (false, L("\(n) is paused.", "\(n) ist pausiert.")) }
        if p.building { return (false, L("\(n) is building right now.", "\(n) baut gerade.")) }
        if p.failed { return (false, L("No: the newest deploy of \(n) failed.", "Nein: der neueste Deploy von \(n) ist fehlgeschlagen.")) }
        if p.unknown || (p.liveAt == nil && p.liveSha == nil && !p.neverDeployed) {
            return (nil, L("\(n): not known from the last state read.", "\(n): aus dem letzten Stand nicht bekannt."))
        }
        if p.neverDeployed { return (false, L("No: \(n) was never deployed.", "Nein: \(n) wurde noch nie deployt.")) }
        if p.changed { return (false, L("Not the newest: newer changes of \(n) wait to deploy.", "Nicht der neueste Stand: neuere Änderungen von \(n) warten auf den Deploy.")) }
        if p.foreignRepo { return (true, L("The last deploy of \(n) is live; its repository is not compared.", "Der letzte Deploy von \(n) ist live; das Repository wird nicht verglichen.")) }
        return (true, L("Yes, \(n) is live.", "Ja, \(n) ist live."))
    }
    /// The rows of the card under Siri's answer: failed and building first, then waiting. None with hidden names.
    static func cardRows(_ projects: [PhoneProject], hideNames: Bool = false, limit: Int = 5) -> [PhoneProject] {
        if hideNames { return [] }
        return Array(cardList(projects).prefix(limit))
    }
    /// Each project once: a broken one with new commits waits too, but is listed as failed.
    private static func cardList(_ projects: [PhoneProject]) -> [PhoneProject] {
        projects.filter { $0.group == .attention } + projects.waitingOnly.filter { $0.group != .attention }
    }
    /// How many projects the card leaves out ("and 4 more" under the rows); 0 with hidden names, as the card then shows none.
    static func cardOverflow(_ projects: [PhoneProject], hideNames: Bool = false, limit: Int = 5) -> Int {
        hideNames ? 0 : max(0, cardList(projects).count - limit)
    }
    /// "and 4 more" / "und 4 weitere" for the card, nil when nothing is left out.
    static func cardOverflowText(_ projects: [PhoneProject], hideNames: Bool = false, limit: Int = 5) -> String? {
        let n = cardOverflow(projects, hideNames: hideNames, limit: limit)
        return n == 0 ? nil : L("and \(n) more", "und \(n) weitere")
    }
    /// A state older than this gets its age said; a fresh one is just the answer (IDEEN-12 C30).
    static let ageSaidAfter: TimeInterval = 15 * 60
    static func age(_ at: Date?, now: Date = Date()) -> String {
        guard let at, now.timeIntervalSince(at) > ageSaidAfter else { return "" }
        let rel = at.formatted(Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide, locale: appLocale))
        return L(" As of \(rel); open the app for the newest state.", " Stand \(rel); die App zeigt den neuesten.")
    }
}
