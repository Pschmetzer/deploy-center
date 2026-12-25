// Deploy Center — What the Shortcuts actions (AppIntents.swift) say, without AppIntents, so the tests can
// check it: what waits, one project's state, why a deploy from Shortcuts is refused, and finding a project by name.

import Foundation

@MainActor enum IntentText {
    static func speed(_ s: SpeedStatus) -> String {
        let state = s.active == true ? L("The speed mode is running.", "Der Speed-Modus läuft.")
            : s.on == true ? L("The speed mode is on, but not running.", "Der Speed-Modus ist an, läuft aber nicht.")
            : L("The speed mode is off.", "Der Speed-Modus ist aus.")
        return state + " " + L("\(s.backlog ?? 0) pull requests left, \(s.mergedLastHour ?? 0) merged in the last hour.",
                               "\(s.backlog ?? 0) Pull Requests übrig, \(s.mergedLastHour ?? 0) in der letzten Stunde gemergt.")
    }

    /// "1 open finding, 1 high." / "1 offener Fund, davon 1 hoch."
    static func codexFindings(open: Int, high: Int) -> String {
        open == 1 ? L("1 open finding, \(high) high.", "1 offener Fund, davon \(high) hoch.")
                  : L("\(open) open findings, \(high) high.", "\(open) offene Funde, davon \(high) hoch.")
    }

    /// How many names a spoken answer lists before "and 3 more".
    static let maxNames = 5

    /// Why "deploy everything" has nothing to do; with a doubt, that instead.
    static func nothingToDeploy(doubt: String?) -> String { doubt.map { $0 + "." } ?? L("Nothing is waiting to deploy.", "Nichts wartet auf einen Deploy.") }

    /// "3 projects wait to go live: shop (2 commits waiting), docs, api." or "Everything merged is live."
    /// `rows` are the waiting rows already (Store.isWaiting), in the order to name them.
    static func waiting(_ rows: [Item], doubt: String? = nil) -> String {
        guard !rows.isEmpty else { return doubt.map { $0 + "." } ?? L("Everything merged is live.", "Alles Gemergte ist live.") }
        let names = rows.prefix(maxNames).map { Demo.mask($0.name) + " (" + Row.waitingText($0) + ")" }
        let more = rows.count > maxNames ? L(" and \(rows.count - maxNames) more", " und \(rows.count - maxNames) weitere") : ""
        let head = rows.count == 1 ? L("1 project waits to go live: ", "1 Projekt wartet darauf, live zu gehen: ")
                                   : L("\(rows.count) projects wait to go live: ", "\(rows.count) Projekte warten darauf, live zu gehen: ")
        return head + names.joined(separator: ", ") + more + "." + (doubt.map { " " + $0 + "." } ?? "")
    }

    /// "shop on Vercel: deploying." / "… failed (build failed)." / "… live, 2 commits waiting." / "… live."
    static func status(_ i: Item) -> String {
        let head = Demo.mask(i.name) + L(" on ", " auf ") + i.platform.rawValue + ": "
        if i.state.isActive { return head + L("deploying now.", "wird gerade deployt.") }
        // A deploy that failed here comes first: the platform's fields are from before it until the next reload.
        if case .failed(let why) = i.state {
            return head + L("the newest deploy failed", "der neueste Deploy ist fehlgeschlagen") + (why.isEmpty ? "." : " (" + why + ").")
        }
        // Also a first deploy that failed: no production deploy yet, but a failed attempt.
        if MenuBarSummary.isFailed(i) {
            let why = DeployState.text(i.latestState ?? i.lastState ?? "")
            return head + L("the newest deploy failed", "der neueste Deploy ist fehlgeschlagen") + " (" + why + ")."
        }
        if i.lastAt == nil && i.lastSha == nil { return head + L("never deployed.", "noch nie deployt.") }
        if i.hasNewCommits { return head + L("live, but ", "live, aber ") + Row.waitingText(i) + "." }
        if i.headUnknown { return head + i.unknownText }
        return head + L("live, nothing waiting.", "live, nichts wartet.")
    }

    /// Why Shortcuts may not deploy this row; nil when it may ask. Nothing here starts a build.
    /// The failed projects, named. With a list unread (`doubt`) it never says that nothing failed.
    static func failed(_ rows: [Item], doubt: String?) -> String {
        guard !rows.isEmpty else {
            return doubt.map { L("No failed deploy seen, but: \($0).", "Kein fehlgeschlagener Deploy zu sehen, aber: \($0).") }
                ?? L("No deploy failed.", "Kein Deploy ist fehlgeschlagen.")
        }
        return rows.prefix(maxNames).map { status($0) }.joined(separator: " ")
            + (rows.count > maxNames ? L(" And \(rows.count - maxNames) more.", " Und \(rows.count - maxNames) weitere.") : "")
            + (doubt.map { " " + $0 + "." } ?? "")
    }

    static func deployRefusal(_ i: Item, observer: Bool) -> String? {
        if observer { return L("Observer mode is on: this Mac does not deploy.", "Der Beobachtermodus ist an: Dieser Mac deployt nicht.") }
        if !i.deployable { return L("\(Demo.mask(i.name)) cannot be deployed from Deploy Center.", "\(Demo.mask(i.name)) lässt sich nicht aus Deploy Center deployen.") }
        if i.state.isActive { return L("\(Demo.mask(i.name)) is deploying already.", "\(Demo.mask(i.name)) wird schon deployt.") }
        return nil
    }

    /// The question before a deploy from Shortcuts.
    static func deployQuestion(_ i: Item) -> String {
        let what = i.hasNewCommits ? Row.waitingText(i) : L("nothing new, the same commit again", "nichts Neues, derselbe Commit nochmal")
        return L("Deploy \(Demo.mask(i.name)) on \(i.platform.rawValue) to production? (\(what))",
                 "\(Demo.mask(i.name)) auf \(i.platform.rawValue) in Produktion deployen? (\(what))")
    }

    /// Projects whose shown name contains `text` (case and accents ignored); an exact name first. Hidden rows stay out.
    static func matching(_ text: String, in items: [Item], hidden: (Item) -> Bool = { _ in false }) -> [Item] {
        let q = text.trimmingCharacters(in: .whitespaces)
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        // The name Shortcuts shows (the stand-in in demo mode), so what is seen can be searched.
        let name: (Item) -> String = { Demo.mask($0.name) }
        let rows = items.filter { !hidden($0) && (q.isEmpty || name($0).range(of: q, options: opts) != nil) }
        return rows.sorted { a, b in
            let ea = name(a).compare(q, options: opts) == .orderedSame, eb = name(b).compare(q, options: opts) == .orderedSame
            if ea != eb { return ea }
            return name(a).localizedStandardCompare(name(b)) == .orderedAscending
        }
    }
}
