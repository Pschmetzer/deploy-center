// Deploy Center for iPhone — Small rules of the team's day (IDEEN-74 Nachträge): times said the same way everywhere,
// the approvals list in a useful order, typing the project name to confirm, old notification actions that must not
// deploy a newer commit, who is building what, new and renamed projects, a contact when something fails, and the lines
// of the handover, morning and evening notes. Pure; nothing here starts, stops or asks for anything.

import Foundation

enum TeamDaily {
    // MARK: Time

    /// "14:02 · 5 min ago", with the zone's abbreviation when the team's zone is not the device's (1361, 1362).
    /// `locale`: the app's (its 12 or 24 hour clock); without one, Germany or the US.
    static func when(_ at: Date, now: Date, team: TimeZone?, device: TimeZone = .current, german: Bool, locale: Locale? = nil) -> String {
        let zone = team ?? device
        let f = DateFormatter()
        f.locale = locale ?? Locale(identifier: german ? "de_DE" : "en_US")
        f.timeZone = zone
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let today = cal.isDate(at, inSameDayAs: now)
        if german { f.dateFormat = today ? "HH:mm" : "d.M. HH:mm" } else { f.setLocalizedDateFormatFromTemplate(today ? "jmm" : "MMMdjmm") }
        var abs = f.string(from: at)
        if zone.secondsFromGMT(for: at) != device.secondsFromGMT(for: at) || zone.identifier != device.identifier {
            abs += " " + (zone.abbreviation(for: at) ?? zone.identifier)
        }
        return abs + " · " + ago(now.timeIntervalSince(at), german: german)
    }

    static func ago(_ s: TimeInterval, german: Bool) -> String {
        let m = Int(s / 60)
        if s < 0 { return german ? "in \(Int(-s / 60) + 1) min" : "in \(Int(-s / 60) + 1) min" }
        if m < 1 { return german ? "gerade eben" : "just now" }
        if m < 60 { return german ? "vor \(m) min" : "\(m) min ago" }
        if m < 48 * 60 { return german ? "vor \(m / 60) h" : "\(m / 60) h ago" }
        return german ? "vor \(m / 1440) Tagen" : "\(m / 1440) days ago"
    }

    // MARK: Approvals

    struct Asking: Equatable {
        var id: String
        var waitingSince: Date?
        /// 0 standard, 1 normal, 2 emergency, or the count of risk hints; higher first.
        var risk: Int
    }

    /// Risk × age (1442): a score of the hours waited times (1 + risk); higher first, no time last, then by id.
    static func sorted(_ list: [Asking], now: Date) -> [Asking] {
        func score(_ a: Asking) -> Double {
            guard let w = a.waitingSince else { return -1 }
            return max(0, now.timeIntervalSince(w) / 3600) * Double(1 + max(0, a.risk)) + Double(a.risk) * 0.001
        }
        return list.sorted { score($0) != score($1) ? score($0) > score($1) : $0.id < $1.id }
    }

    // MARK: Confirming

    /// Typed name against the project name: case and outer spaces ignored (1473). An empty name never matches.
    static func confirms(typed: String, project: String) -> Bool {
        let a = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !a.isEmpty && a == project.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The count typed for a bulk deploy (1474).
    static func confirms(typed: String, count: Int) -> Bool { Int(typed.trimmingCharacters(in: .whitespaces)) == count && count > 0 }

    /// "started by dev-two": said before cancelling or rolling back someone else's deploy (1476, 1477); nil when it is mine.
    static func someoneElse(starter: String?, me: String?) -> String? {
        guard let s = starter, !s.isEmpty, s.lowercased() != (me ?? "").lowercased() else { return nil }
        return L("Started by \(s).", "Gestartet von \(s).")
    }

    // MARK: Stale actions

    enum Act: Equatable { case deploy, openOnly }

    /// A notification action, deep link or handoff names the sha it was made for. When the project waits on another sha
    /// now, it only opens the project and never deploys (1483–1486). Without a sha on either side it only opens.
    static func action(madeFor sha: String?, headNow: String?) -> Act {
        guard let a = sha?.lowercased(), let b = headNow?.lowercased(), a.count >= 7, b.count >= 7 else { return .openOnly }
        return (a.hasPrefix(b) || b.hasPrefix(a)) ? .deploy : .openOnly
    }

    // MARK: Who builds what

    struct Running: Equatable { var project: String; var env: String; var starter: String?; var since: Date? }

    /// Running builds grouped by who started them (1507); unknown starters under "?". Groups sorted by name.
    static func byStarter(_ list: [Running]) -> [(String, [Running])] {
        let g = Dictionary(grouping: list) { $0.starter?.isEmpty == false ? $0.starter! : "?" }
        return g.keys.sorted().map { ($0, g[$0]!.sorted { $0.project < $1.project }) }
    }

    /// Someone else builds the same project and environment right now (1509, 1508).
    static func conflict(_ list: [Running], project: String, env: String, me: String?) -> Running? {
        list.first { $0.project == project && $0.env.lowercased() == env.lowercased() && someoneElse(starter: $0.starter, me: me) != nil }
    }

    static func conflictText(_ r: Running) -> String {
        L("\(r.starter ?? "Someone") is deploying \(r.project) right now.", "\(r.starter ?? "Jemand") deployt gerade \(r.project).")
    }

    /// "I deploy shop-web in 10 min" for the team chat (1511).
    static func reservation(project: String, minutes: Int, german: Bool) -> String {
        german ? "Ich deploye \(project) in \(minutes) min. Bitte bis dahin nichts dorthin deployen."
               : "I'm deploying \(project) in \(minutes) min. Please hold other deploys to it until then."
    }

    // MARK: Projects that come and go

    struct Known: Equatable { var id: String; var name: String }

    /// Projects the host lists now that were not there at the last read, per account (1518, 1519). A first read (no
    /// earlier list) reports nothing: everything would be "new".
    static func newSince(_ now: [Known], before: [Known]?) -> [Known] {
        guard let b = before else { return [] }
        let ids = Set(b.map(\.id))
        return now.filter { !ids.contains($0.id) }
    }

    /// Projects renamed at the host: same id, new name (1522). Pins, roles and notes follow the id.
    static func renamed(_ now: [Known], before: [Known]) -> [(from: String, to: String)] {
        let old = Dictionary(before.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return now.compactMap { k in old[k.id].flatMap { $0 != k.name ? (from: $0, to: k.name) : nil } }
    }

    /// Keys of settings (pins, roles) moved from old names to new ones (1522, 1523).
    static func carried<V>(_ map: [String: V], renames: [(from: String, to: String)]) -> [String: V] {
        var m = map
        for r in renames { if let v = m.removeValue(forKey: r.from), m[r.to] == nil { m[r.to] = v } }
        return m
    }

    /// Projects gone at the host whose pins, notes or rules are still kept: offered for cleanup, never removed by itself (1521).
    static func gone(kept: [String], now: [Known]) -> [String] {
        let names = Set(now.map(\.name)), ids = Set(now.map(\.id))
        return kept.filter { !names.contains($0) && !ids.contains($0) }.sorted()
    }

    /// A team-file key that names a project by id: "vercel:prj_…" or "render:srv-…" (1524).
    static func idKey(_ key: String) -> (platform: String, id: String)? {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, ["vercel", "render", "netlify", "railway", "fly", "heroku"].contains(parts[0].lowercased()), !parts[1].isEmpty else { return nil }
        return (parts[0].lowercased(), parts[1])
    }

    /// The team-file entry for a project: by id first, then by name.
    static func entryKey(platform: String, id: String, name: String, keys: [String]) -> String? {
        keys.first { k in idKey(k).map { $0.platform == platform.lowercased() && $0.id == id } ?? false } ?? (keys.contains(name) ? name : nil)
    }

    /// Names that appear in more than one account: the team file should use the id (1525).
    static func ambiguous(_ byAccount: [String: [String]]) -> [String] {
        var seen: [String: Int] = [:]
        for (_, names) in byAccount { for n in Set(names) { seen[n, default: 0] += 1 } }
        return seen.filter { $0.value > 1 }.map(\.key).sorted()
    }

    /// "Contact: team-web" when a deploy fails, from the owners (1526).
    static func contact(owner: String?, escalation: [String] = []) -> String? {
        if let o = owner, !o.isEmpty { return L("Contact: \(o)", "Ansprechpartner: \(o)") }
        return escalation.first.map { L("Contact: \($0)", "Ansprechpartner: \($0)") }
    }

    // MARK: Notes of the day

    struct Day: Equatable {
        var approvalsOpen = 0, approvalsForMe = 0, exceptionsActive = 0, breakGlassToday = 0
        var freezeUntil: String?
        var nextWindow: String?
    }

    /// Lines the handover note adds (1512, 1513).
    static func handoverLines(_ d: Day) -> [String] {
        var out: [String] = []
        if d.approvalsOpen > 0 { out.append(L("Open approvals: \(d.approvalsOpen)", "Offene Freigaben: \(d.approvalsOpen)")) }
        if d.exceptionsActive > 0 { out.append(L("Exceptions in force: \(d.exceptionsActive)", "Gültige Ausnahmen: \(d.exceptionsActive)")) }
        if let f = d.freezeUntil { out.append(L("Freeze until \(f)", "Freeze bis \(f)")) }
        if let w = d.nextWindow { out.append(L("Next deploy window: \(w)", "Nächstes Deploy-Fenster: \(w)")) }
        return out
    }

    /// The morning note's line (1514).
    static func morningLine(_ d: Day) -> String? {
        d.approvalsForMe > 0 ? L("Waiting for your approval: \(d.approvalsForMe)", "Wartet auf deine Freigabe: \(d.approvalsForMe)") : nil
    }

    /// The evening note's line (1515).
    static func eveningLine(_ d: Day) -> String? {
        d.breakGlassToday > 0 ? L("Break-glass used today: \(d.breakGlassToday)", "Break-Glass heute genutzt: \(d.breakGlassToday)") : nil
    }

    /// Monday's card for admins (1516): only on Mondays, only with something to look at.
    static func mondayCard(now: Date, zone: TimeZone, exceptionsEnding: Int, keysDue: Int, hygiene: Int) -> [String]? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        guard cal.component(.weekday, from: now) == 2 else { return nil }
        var out: [String] = []
        if exceptionsEnding > 0 { out.append(L("Exceptions ending this week: \(exceptionsEnding)", "Ausnahmen enden diese Woche: \(exceptionsEnding)")) }
        if keysDue > 0 { out.append(L("Keys to rotate: \(keysDue)", "Schlüssel zu erneuern: \(keysDue)")) }
        if hygiene > 0 { out.append(L("Hygiene findings: \(hygiene)", "Hygiene-Punkte: \(hygiene)")) }
        return out.isEmpty ? nil : out
    }

    /// Logins whose role or ownership changed between two team files, for a note to them (1529).
    static func roleChanges(old: [String: String], new: [String: String]) -> [(login: String, from: String?, to: String?)] {
        Set(old.keys).union(new.keys).sorted().compactMap { k in old[k] == new[k] ? nil : (login: k, from: old[k], to: new[k]) }
    }

    // MARK: Rolling releases

    /// Vercel rolling release: "Rolling out: 25 % (stage 2 of 4)" (1402); nil when none is active.
    static func rolling(percent: Int?, stage: Int?, stages: Int?, state: String?) -> String? {
        guard let p = percent, state?.lowercased() == "active" || state == nil else { return nil }
        let pc = min(100, max(0, p))
        if let s = stage, let n = stages, n > 0 {
            return L("Rolling out: \(pc) % (stage \(s) of \(n))", "Wird ausgerollt: \(pc) % (Stufe \(s) von \(n))")
        }
        return L("Rolling out: \(pc) %", "Wird ausgerollt: \(pc) %")
    }

    // MARK: Environments

    enum Env: String, Equatable { case production, staging, preview }

    /// The host's environment name to the rule block it falls under (1392, 1393): Render PR previews and Vercel
    /// previews are previews; custom environments named like staging are staging; the rest is production.
    static func env(_ name: String, prPreview: Bool = false) -> Env {
        let n = name.lowercased()
        if prPreview || n.contains("preview") || n.hasPrefix("pr-") { return .preview }
        if ["staging", "stage", "qa", "test", "uat"].contains(where: { n.contains($0) }) { return .staging }
        return .production
    }

    /// A custom environment in words, with the rules it falls under when that is staging; <shown>: its name, masked.
    static func environmentLine(_ name: String, shown: String) -> String {
        env(name) == .staging ? L("Environment \(shown) (counts as staging)", "Umgebung \(shown) (zählt als Staging)")
                              : L("Environment \(shown)", "Umgebung \(shown)")
    }
}
