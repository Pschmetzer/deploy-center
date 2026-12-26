// Deploy Center for iPhone — An incident on one project: started from a failed project, a timeline that the app's own actions
// fill in (rollback, deploy again, fixed), notes, a severity in the team's words, and at the end a summary, an escalation text, a
// status page draft and a blameless postmortem template with the same headings as `deploys incident start` (lib/x-incident.sh).
// Pure logic (Foundation only), so ios/Tests and ios/Tests/team-rules.sh can check it on Linux too. Nothing here starts, stops or
// rolls back a deploy, and nothing freezes on its own: a SEV1 only suggests a freeze.

import Foundation

/// SEV1 (worst) to SEV4. The team file can give each one its own meaning (`severities` in deploy-center.json).
enum Severity: Int, Codable, CaseIterable, Comparable {
    case sev1 = 1, sev2, sev3, sev4
    static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    var label: String { "SEV\(rawValue)" }
    /// "sev1", "SEV-1", "sev 2", "P1", "1".
    static func parse(_ s: String) -> Severity? {
        let t = s.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        let digits = t.hasPrefix("sev") ? String(t.dropFirst(3)) : t.hasPrefix("p") ? String(t.dropFirst()) : t
        return Int(digits).flatMap(Severity.init(rawValue:))
    }
    /// The meaning when the team file gives none.
    var meaning: String {
        switch self {
        case .sev1: return L("Down for everyone, or data at risk", "Für alle ausgefallen, oder Daten in Gefahr")
        case .sev2: return L("A main feature is broken for many", "Eine Hauptfunktion ist für viele kaputt")
        case .sev3: return L("Degraded, a workaround exists", "Eingeschränkt, es gibt einen Umweg")
        case .sev4: return L("Minor, no hurry", "Klein, keine Eile")
        }
    }
    /// The team's meaning (from `severities`), else the built-in one.
    func meaning(_ team: [Severity: String]) -> String { team[self].flatMap { $0.isEmpty ? nil : $0 } ?? meaning }
}

struct Incident: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case detected, started, rollback, redeploy, severity, providerOutage, note, handedOver, fixed, ended
        var word: String {
            switch self {
            case .detected: return L("Detected", "Erkannt")
            case .started: return L("Incident started", "Vorfall gestartet")
            case .rollback: return L("Rollback", "Rollback")
            case .redeploy: return L("Deployed again", "Erneut deployt")
            case .severity: return L("Severity", "Schweregrad")
            case .providerOutage: return L("Host outage", "Anbieter-Ausfall")
            case .note: return L("Note", "Notiz")
            case .handedOver: return L("Handed over", "Übergeben")
            case .fixed: return L("Fixed", "Behoben")
            case .ended: return L("Ended", "Beendet")
            }
        }
    }
    struct Event: Codable, Equatable {
        var at: Date
        var kind: Kind
        var text: String
    }
    /// The deploy to go back to: READY, not the live one.
    struct LastGood: Codable, Equatable {
        var id: String
        var sha: String?
        var title: String?
        var at: Date?
    }

    var id: String
    /// The project's key (provider/id) and the name shown when it started.
    var project: String
    var name: String
    var platform: String
    /// When the failure was first told (the failure note), for MTTA. Nil: not known.
    var detectedAt: Date?
    var startedAt: Date
    var endedAt: Date?
    var severity: Severity?
    var lastGood: LastGood?
    /// The host's status page reported an outage when it started: likely not our own fault.
    var providerOutage = false
    var impact = ""
    var cause = ""
    var events: [Event] = []
    /// Who is told, in order: `escalation` of deploy-center.json when it started. Optional: older stored incidents have none.
    var chain: [String]?

    static let maxChain = 10
    /// The team file's chain as it is kept: masked one-liners, empty ones left out, at most `maxChain`.
    static func keptChain(_ names: [String]) -> [String]? {
        let l = names.map(safe).filter { !$0.isEmpty }.prefix(maxChain)
        return l.isEmpty ? nil : Array(l)
    }
    /// "Ann → Ben"; nil without a chain or while names are hidden (they are people).
    func chainText(hideName: Bool = false) -> String? { hideName ? nil : chain.map { $0.joined(separator: " → ") } }

    static let maxText = 500
    /// One line, masked (a key typed into a note never stays), cut; empty when masking is unavailable.
    static func safe(_ s: String) -> String {
        let one = String(String.UnicodeScalarView(s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
        guard let m = LogMask.mask(one.trimmingCharacters(in: .whitespaces)) else { return "" }
        return m.count > maxText ? String(m.prefix(maxText - 1)) + "…" : m
    }
    static let maxEvents = 200

    var open: Bool { endedAt == nil }

    /// A new incident on `project`. `failedAt`: when its newest deploy failed; `noteAt`: when this phone told about it.
    static func start(project: String, name: String, platform: String, failedAt: Date?, noteAt: Date?, lastGood: LastGood?,
                      providerOutage: Bool, chain: [String] = [], now: Date = Date()) -> Incident {
        var i = Incident(id: "\(project)@\(Int(now.timeIntervalSince1970))", project: project, name: name, platform: platform,
                         detectedAt: noteAt ?? failedAt, startedAt: now, lastGood: lastGood, providerOutage: providerOutage)
        i.chain = Self.keptChain(chain)
        if let d = failedAt ?? noteAt, d <= now { i.events.append(Event(at: d, kind: .detected, text: L("Deploy failed", "Deploy fehlgeschlagen"))) }
        var text = L("Started from the iPhone", "Vom iPhone gestartet")
        if let g = lastGood { text += " · " + L("last good: \(g.sha.map { String($0.prefix(7)) } ?? g.id)", "letzter guter Stand: \(g.sha.map { String($0.prefix(7)) } ?? g.id)") }
        i.events.append(Event(at: now, kind: .started, text: text))
        if providerOutage { i.events.append(Event(at: now, kind: .providerOutage, text: L("\(platform) reports an outage", "\(platform) meldet eine Störung"))) }
        return i
    }

    /// One line on the timeline: cut, without control characters, and never after the end.
    mutating func add(_ kind: Kind, _ text: String = "", at: Date = Date()) {
        guard open || kind == .note else { return }
        events.append(Event(at: at, kind: kind, text: Self.safe(text)))
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
        if kind == .providerOutage { providerOutage = true }
    }

    mutating func setSeverity(_ s: Severity, team: [Severity: String] = [:], at: Date = Date()) {
        guard severity != s else { return }
        severity = s
        add(.severity, "\(s.label): \(s.meaning(team))", at: at)
    }

    /// Impact and likely cause as typed so far, kept while the incident is open.
    mutating func draft(impact: String, cause: String) {
        guard open else { return }
        self.impact = Self.safe(impact)
        self.cause = Self.safe(cause)
    }

    mutating func end(impact: String, cause: String, at: Date = Date()) {
        guard open else { return }
        draft(impact: impact, cause: cause)
        add(.ended, at: at)
        endedAt = at
    }

    // MARK: Numbers

    func duration(now: Date = Date()) -> TimeInterval { max(0, (endedAt ?? now).timeIntervalSince(detectedAt ?? startedAt)) }
    /// Time to acknowledge: from the failure note to "incident started".
    var mtta: TimeInterval? { detectedAt.map { max(0, startedAt.timeIntervalSince($0)) } }
    /// Time to recover: from the failure to the end.
    var mttr: TimeInterval? { endedAt.map { max(0, $0.timeIntervalSince(detectedAt ?? startedAt)) } }
    /// Open longer than a day: a reminder to close it.
    func overdue(now: Date = Date()) -> Bool { open && now.timeIntervalSince(startedAt) > 24 * 3600 }
    /// A SEV1 that is still open: suggest closing deploys (only a suggestion; a tap and the freeze rules decide).
    var suggestsFreeze: Bool { open && severity == .sev1 }

    static func minutes(_ t: TimeInterval) -> String {
        let m = Int((t / 60).rounded())
        if m < 60 { return L("\(m) min", "\(m) Min.") }
        let h = m / 60, r = m % 60
        return r == 0 ? L("\(h) h", "\(h) Std.") : L("\(h) h \(r) min", "\(h) Std. \(r) Min.")
    }

    // MARK: Texts to share

    /// The name to show: masked names stay masked.
    private func shown(_ hideName: Bool) -> String { hideName ? L("a project", "ein Projekt") : name }

    /// "shop is down for 25 min, rollback is running." The short text for a chat or a call.
    func escalation(now: Date = Date(), rollbackRunning: Bool = false, hideName: Bool = false) -> String {
        let n = shown(hideName)
        if !open {
            return L("\(n) was failing for \(Self.minutes(duration(now: now))), resolved.", "\(n) war \(Self.minutes(duration(now: now))) gestört, behoben.")
        }
        var out = L("\(n) has been failing for \(Self.minutes(duration(now: now)))", "\(n) ist seit \(Self.minutes(duration(now: now))) gestört")
        if let s = severity { out += " (\(s.label))" }
        if rollbackRunning { out += L(", rollback is running", ", Rollback läuft") }
        else if events.contains(where: { $0.kind == .rollback }) { out += L(", rolled back", ", zurückgerollt") }
        if providerOutage { out += L(". \(platform) reports an outage", ". \(platform) meldet eine Störung") }
        out += "."
        if let c = chainText(hideName: hideName) { out += " " + L("Escalation: ", "Eskalation: ") + c }
        return out
    }

    /// The end summary: duration, impact, likely cause, timeline. Plain text, for the share sheet.
    func summary(now: Date = Date(), hideName: Bool = false, timeZone: TimeZone = .current) -> String {
        var lines = [L("Incident: \(shown(hideName))", "Vorfall: \(shown(hideName))") + (severity.map { " · \($0.label)" } ?? "")]
        lines.append(L("Duration: ", "Dauer: ") + Self.minutes(duration(now: now)) + (open ? L(" (still open)", " (noch offen)") : ""))
        if let a = mtta { lines.append(L("Time to acknowledge: ", "Zeit bis zur Reaktion: ") + Self.minutes(a)) }
        if !impact.isEmpty { lines.append(L("Impact: ", "Auswirkung: ") + impact) }
        let c = cause.isEmpty ? (providerOutage ? L("\(platform) outage (status page)", "Störung bei \(platform) (Statusseite)") : "") : cause
        if !c.isEmpty { lines.append(L("Likely cause: ", "Vermutete Ursache: ") + c) }
        lines.append("")
        lines.append(L("Timeline", "Zeitachse"))
        for e in events.sorted(by: { $0.at < $1.at }) {
            lines.append("- " + stamp(e.at, timeZone) + " " + e.kind.word + (e.text.isEmpty ? "" : ": " + e.text))
        }
        return lines.joined(separator: "\n")
    }

    /// A blameless postmortem in Markdown, with the headings of `deploys incident start`, so both end up alike.
    func postmortem(hideName: Bool = false, timeZone: TimeZone = .current, withDuration: Bool = true) -> String {
        let day = Self.day(startedAt, timeZone)
        let rolled = events.contains { $0.kind == .rollback } ? L("yes", "ja") : L("no", "nein")
        var out = "# " + L("Postmortem", "Postmortem") + ": " + shown(hideName) + "\n\n"
        out += "- " + L("Date", "Datum") + ": \(day)\n- " + L("Project", "Projekt") + ": \(shown(hideName))\n- " + L("Rolled back", "Zurückgerollt") + ": \(rolled)\n"
        if let s = severity { out += "- " + L("Severity", "Schweregrad") + ": \(s.label)\n" }
        if withDuration { out += "- " + L("Duration", "Dauer") + ": " + Self.minutes(duration()) + "\n" }
        if let c = chainText(hideName: hideName) { out += "- " + L("Escalation chain", "Eskalationskette") + ": \(c)\n" }
        out += "\n"
        out += L("_Blameless: we look at what the system made easy or hard, not at who did what._", "_Ohne Schuldzuweisung: Wir schauen darauf, was das System leicht oder schwer gemacht hat, nicht wer was getan hat._") + "\n\n"
        out += "## " + L("What happened", "Was ist passiert") + "\n\n"
        out += "## " + L("Impact (who, how long)", "Auswirkung (wer, wie lange)") + "\n\n" + (impact.isEmpty ? "" : impact + "\n\n")
        out += "## " + L("Timeline", "Zeitachse") + "\n\n"
        for e in events.sorted(by: { $0.at < $1.at }) { out += "- " + stamp(e.at, timeZone) + " " + e.kind.word + (e.text.isEmpty ? "" : ": " + e.text) + "\n" }
        out += "\n## " + L("Root cause", "Ursache") + "\n\n" + (cause.isEmpty ? "" : cause + "\n\n")
        out += "## " + L("What went well / what did not", "Was lief gut / was nicht") + "\n\n"
        out += "## " + L("Follow-ups (owner, date)", "Folgeaufgaben (wer, bis wann)") + "\n"
        return out
    }

    /// The same template after a rollback that had no incident: the date and the rollback are filled in, how long it
    /// lasted is not known.
    static func postmortemAfterRollback(name: String, platform: String, at: Date, noted: String, hideName: Bool = false,
                                        timeZone: TimeZone = .current) -> String {
        var i = Incident(id: "rollback", project: "", name: name, platform: platform, startedAt: at)
        i.add(.rollback, noted, at: at)
        return i.postmortem(hideName: hideName, timeZone: timeZone, withDuration: false)
    }

    /// A draft for a customer status page, in the person's language. `service`: the name customers know (nil: "our service").
    enum Phase: String, CaseIterable { case investigating, identified, monitoring, resolved }
    static func statusText(_ phase: Phase, service: String? = nil) -> String {
        let s = service.flatMap { $0.isEmpty ? nil : $0 } ?? L("our service", "unser Dienst")
        switch phase {
        case .investigating: return L("We are investigating problems with \(s). We will post an update within 30 minutes.",
                                      "Wir untersuchen Probleme mit \(s). Ein Update folgt innerhalb von 30 Minuten.")
        case .identified: return L("We have found the cause of the problems with \(s) and are working on a fix.",
                                   "Wir haben die Ursache der Probleme mit \(s) gefunden und arbeiten an einer Lösung.")
        case .monitoring: return L("A fix for \(s) is live. We are watching to make sure it holds.",
                                   "Eine Lösung für \(s) ist live. Wir beobachten, ob sie hält.")
        case .resolved: return L("The problems with \(s) are resolved. Thank you for your patience.",
                                 "Die Probleme mit \(s) sind behoben. Danke für die Geduld.")
        }
    }

    /// The time of a timeline entry, with its date when the entries run over more than one day.
    func stamp(_ d: Date, _ tz: TimeZone = .current) -> String {
        Set(events.map { Self.day($0.at, tz) }).count > 1 ? Self.day(d, tz) + " " + Self.clock(d, tz) : Self.clock(d, tz)
    }
    static func clock(_ d: Date, _ tz: TimeZone) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        let p = c.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
    }
    static func day(_ d: Date, _ tz: TimeZone) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        let p = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    // MARK: The last good deploy

    /// One deploy of the history, as far as the choice needs it.
    struct Candidate: Equatable {
        var id: String
        var state: String
        var at: Date?
        var current: Bool
        var sha: String? = nil
        var title: String? = nil
    }
    /// The newest deploy that was READY (or live), is not the live one and is not older than `maxAgeDays` (nil: any age).
    /// `records` newest first, as the hosts list them.
    static func lastGood(_ records: [Candidate], maxAgeDays: Int? = nil, now: Date = Date()) -> LastGood? {
        records.first { r in
            ["ready", "live", "deactivated"].contains(r.state.lowercased()) && !r.current
                && (maxAgeDays.map { m in r.at.map { now.timeIntervalSince($0) <= Double(m) * 86_400 } ?? false } ?? true)
        }.map { LastGood(id: $0.id, sha: $0.sha, title: $0.title, at: $0.at) }
    }
}

/// MTTA and MTTR of a set of incidents, for the weekly report.
enum IncidentStats {
    struct Numbers: Equatable { var count: Int; var open: Int; var mtta: TimeInterval?; var mttr: TimeInterval? }
    static func median(_ v: [TimeInterval]) -> TimeInterval? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }
    /// Incidents started on or after `since` (nil: all).
    static func of(_ list: [Incident], since: Date? = nil) -> Numbers {
        let mine = list.filter { i in since.map { i.startedAt >= $0 } ?? true }
        return Numbers(count: mine.count, open: mine.filter(\.open).count,
                       mtta: median(mine.compactMap(\.mtta)), mttr: median(mine.compactMap(\.mttr)))
    }
    /// "Incidents: 2 (1 open) · MTTA 4 min · MTTR 35 min"; nil without any.
    static func line(_ n: Numbers) -> String? {
        guard n.count > 0 else { return nil }
        var out = L("Incidents: \(n.count)", "Vorfälle: \(n.count)") + (n.open > 0 ? L(" (\(n.open) open)", " (\(n.open) offen)") : "")
        if let a = n.mtta { out += " · MTTA " + Incident.minutes(a) }
        if let r = n.mttr { out += " · MTTR " + Incident.minutes(r) }
        return out
    }
}

/// The incidents of this iPhone, kept on the device (UserDefaults, JSON). At most 50; the oldest closed ones go first.
enum IncidentStore {
    static let key = "incidents"
    static let keep = 50
    static func all(_ d: UserDefaults = .standard) -> [Incident] {
        guard let data = d.data(forKey: key) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode([Incident].self, from: data)) ?? []
    }
    static func save(_ list: [Incident], _ d: UserDefaults = .standard) {
        var l = list.sorted { $0.startedAt < $1.startedAt }
        while l.count > keep, let i = l.firstIndex(where: { !$0.open }) { l.remove(at: i) }
        if l.count > keep { l.removeFirst(l.count - keep) }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(l) { d.set(data, forKey: key) }
    }
    static func open(_ d: UserDefaults = .standard) -> [Incident] { all(d).filter(\.open) }
    static func openOne(for project: String, _ d: UserDefaults = .standard) -> Incident? { all(d).last { $0.open && $0.project == project } }
    /// Changes the incident with `id` (nothing when there is none).
    static func update(_ id: String, _ d: UserDefaults = .standard, _ change: (inout Incident) -> Void) {
        var l = all(d)
        guard let i = l.firstIndex(where: { $0.id == id }) else { return }
        change(&l[i])
        save(l, d)
    }
    /// Adds to the open incident of `project` what the app just did (rollback, deploy again, a deploy that went live).
    static func record(_ kind: Incident.Kind, project: String, text: String = "", at: Date = Date(), _ d: UserDefaults = .standard) {
        guard let o = openOne(for: project, d) else { return }
        update(o.id, d) { $0.add(kind, text, at: at) }
    }
    /// The last rollback of each project from this iPhone, with or without an incident: for a week it offers the postmortem.
    static let rollbacksKey = "lastRollbacks", rollbackOfferedFor: TimeInterval = 7 * 24 * 3600
    static func noteRollback(project: String, text: String, at: Date = Date(), _ d: UserDefaults = .standard) {
        var all = (d.dictionary(forKey: rollbacksKey) ?? [:]).filter { _, v in
            ((v as? [String: Any])?["at"] as? Date).map { at.timeIntervalSince($0) < rollbackOfferedFor } ?? false
        }
        all[project] = ["at": at, "text": Incident.safe(text)]
        d.set(all, forKey: rollbacksKey)
    }
    static func recentRollback(project: String, now: Date = Date(), _ d: UserDefaults = .standard) -> (at: Date, text: String)? {
        guard let v = d.dictionary(forKey: rollbacksKey)?[project] as? [String: Any], let at = v["at"] as? Date,
              now.timeIntervalSince(at) < rollbackOfferedFor else { return nil }
        return (at, v["text"] as? String ?? "")
    }
    /// The reminder for incidents open longer than a day: once per incident and day.
    static let remindedKey = "incidentsReminded"
    static func dueReminders(now: Date = Date(), _ d: UserDefaults = .standard) -> [Incident] {
        let seen = Set(d.stringArray(forKey: remindedKey) ?? [])
        let day = Incident.day(now, .current)
        return open(d).filter { $0.overdue(now: now) && !seen.contains($0.id + "@" + day) }
    }
    static func markReminded(_ i: Incident, now: Date = Date(), _ d: UserDefaults = .standard) {
        var seen = d.stringArray(forKey: remindedKey) ?? []
        seen.append(i.id + "@" + Incident.day(now, .current))
        d.set(Array(seen.suffix(100)), forKey: remindedKey)
    }
}

/// "I am on call": failures of production deploys come through although the project is muted, the phone is muted for the
/// day or the quiet hours run. Other notes keep their rules. Off by default; ends by itself at `until`.
enum OnCallMode {
    static let untilKey = "onCallUntil"
    static func active(now: Date = Date(), _ d: UserDefaults = .standard) -> Bool {
        (d.object(forKey: untilKey) as? Date).map { $0 > now } ?? false
    }
    static func set(until: Date?, _ d: UserDefaults = .standard) {
        if let until { d.set(until, forKey: untilKey) } else { d.removeObject(forKey: untilKey) }
    }
    /// Whether a note is told. `kind` as in NotePlan ("failed", "waiting" …); `production`: the failed deploy is a
    /// production one (a preview failure keeps the usual rules); `usual`: what the usual rules say.
    static func wanted(kind: String, production: Bool, onCall: Bool, usual: Bool) -> Bool {
        if onCall && production && kind == "failed" { return true }
        return usual
    }
    /// Until when "on call" lasts when it is turned on: the Mac's rota end (`until` of the phone feed, a day) at 9:00, else 24 hours.
    static func defaultEnd(feedUntil: String?, now: Date = Date(), calendar: Calendar = .current) -> Date {
        if let u = feedUntil, u.count == 10 {
            let p = u.split(separator: "-").compactMap { Int($0) }
            if p.count == 3, let d = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 9)), d > now { return d }
        }
        return now.addingTimeInterval(24 * 3600)
    }
}
