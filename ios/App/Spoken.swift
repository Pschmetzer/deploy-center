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
    static func waiting(_ projects: [PhoneProject], at: Date?, now: Date = Date(), hideNames: Bool = false) -> String {
        // The same rule and count as the app and the widgets (PhoneStore.waitingPRs).
        let waiting = projects.waitingOnly, failed = projects.filter(\.failed)
        let prs = projects.waitingPRCount
        var out = waiting.isEmpty ? L("Nothing waits.", "Nichts wartet.")
            : L("\(plural(prs, ("PR", "PR"), ("PRs", "PRs"))) waiting in \(plural(waiting.count, ("project", "Projekt"), ("projects", "Projekten"))).",
                "\(plural(prs, ("PR", "PR"), ("PRs", "PRs"))) \(prs == 1 ? "wartet" : "warten") in \(plural(waiting.count, ("project", "Projekt"), ("projects", "Projekten"))).")
        if !failed.isEmpty { out += " " + failures(failed, hideNames: hideNames) }
        return out + age(at, now: now)
    }
    /// With "Lock the app" on, Siri and Shortcuts say numbers only: the names are behind the app lock.
    static func failures(_ failed: [PhoneProject], hideNames: Bool = false) -> String {
        if hideNames, !failed.isEmpty {
            return L("\(plural(failed.count, ("project", "Projekt"), ("projects", "Projekte"))) failed. Open the app for the names.",
                     "\(plural(failed.count, ("project", "Projekt"), ("projects", "Projekte"))) \(failed.count == 1 ? "ist" : "sind") fehlgeschlagen. Die Namen zeigt die App.")
        }
        let names = failed.prefix(5).map(\.name).joined(separator: ", ") + (failed.count > 5 ? L(" and \(failed.count - 5) more", " und \(failed.count - 5) weitere") : "")
        return failed.isEmpty ? L("Nothing failed.", "Nichts ist fehlgeschlagen.")
            : L("Failed: \(names).", "Fehlgeschlagen: \(names).")
    }
    /// " Deploys are closed: <reason>. On call: <name>." from the Mac's phone feed (IDEEN-73 146), to follow an answer.
    /// Empty when there is no feed, it is older than a day, or it says neither; the on-call name stays out when names are hidden.
    static func feedNotes(_ f: PhoneFeed?, now: Date = Date(), hideNames: Bool = false) -> String {
        guard let f, f.fresh(now: now) else { return "" }
        var out = ""
        if f.freeze?.closedNow == true {
            let reason = f.freeze?.reason.flatMap { $0.isEmpty ? nil : $0 }
            out += " " + (reason.map { L("Deploys are closed: \($0).", "Deploys sind gesperrt: \($0).") } ?? L("Deploys are closed.", "Deploys sind gesperrt."))
        }
        if !hideNames, let n = f.oncall?.name, !n.isEmpty { out += " " + L("On call: \(n).", "Bereitschaft: \(n).") }
        return out
    }
    /// " Likely cause: …" for the first failed project; nothing when none is known or names are hidden.
    static func cause(_ text: String?, hideNames: Bool) -> String {
        guard !hideNames, let t = text, !t.isEmpty else { return "" }
        return " " + L("Likely cause: \(t)", "Wahrscheinliche Ursache: \(t)")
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
        return Array((projects.filter { $0.group == .attention } + projects.waitingOnly).prefix(limit))
    }
    /// How many projects the card leaves out ("and 4 more" under the rows); 0 with hidden names, as the card then shows none.
    static func cardOverflow(_ projects: [PhoneProject], hideNames: Bool = false, limit: Int = 5) -> Int {
        hideNames ? 0 : max(0, projects.filter { $0.group == .attention }.count + projects.waitingOnly.count - limit)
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
