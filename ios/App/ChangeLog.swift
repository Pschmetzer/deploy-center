// Deploy Center for iPhone — one change history per project (IDEEN-74 L 913, 931–936): deploys and rollbacks, changes
// to production environment variables (names only, never a value), domains and the auto-deploy switch, merged newest
// first; how many changes of each class a month had, the share of emergency changes and the change failure rate per class
// (DORA); and the deploys whose check after going live was not confirmed in time. The same journal words as `deploys
// change-log` (lib/x-change-log.sh). It only reads and counts; nothing here starts or changes anything. Foundation only.

import Foundation

enum ChangeLog {
    enum Kind: String, CaseIterable { case deploy, rollback, env, domain, autoDeploy = "auto-deploy", forced }

    struct Event: Equatable {
        var at: Date
        var kind: Kind
        var project: String
        var title: String
        var by: String?
        var failed = false
        var changeClass: ChangeClass?
    }

    // MARK: Events from each source

    /// A change to environment variables, only for production (a preview's variables are no change to production).
    /// Names only, at most ten, sorted; nil for no names or another target.
    static func envChange(project: String, names: [String], target: String, at: Date, by: String? = nil) -> Event? {
        guard target.lowercased() == "production" else { return nil }
        let n = Array(Set(names.filter { !$0.isEmpty })).sorted()
        guard !n.isEmpty else { return nil }
        let shown = n.prefix(10).joined(separator: ", ") + (n.count > 10 ? " …" : "")
        return Event(at: at, kind: .env, project: project, title: L("Production variables changed: \(shown)", "Produktions-Variablen geändert: \(shown)"), by: by)
    }

    static func domainChange(project: String, domain: String, added: Bool, at: Date, by: String? = nil) -> Event {
        Event(at: at, kind: .domain, project: project,
              title: added ? L("Domain added: \(domain)", "Domain hinzugefügt: \(domain)") : L("Domain removed: \(domain)", "Domain entfernt: \(domain)"), by: by)
    }

    static func autoDeployChange(project: String, on: Bool, at: Date, by: String? = nil) -> Event {
        Event(at: at, kind: .autoDeploy, project: project,
              title: on ? L("Auto-deploy turned on", "Auto-Deploy eingeschaltet") : L("Auto-deploy turned off", "Auto-Deploy ausgeschaltet"), by: by)
    }

    /// A journal line (Mac journal or this phone's audit log) as an event: live, failed, rollback and forced; other
    /// words (notes, skipped, preview) are no change to production. nil for anything that cannot be read.
    static func fromJournal(_ o: [String: Any]) -> Event? {
        guard let name = o["name"] as? String, !name.isEmpty, let result = o["result"] as? String,
              let s = o["at"] as? String, let at = FreezeBreach.date(s) else { return nil }
        let by = (o["by"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let detail = String(((o["detail"] as? String) ?? "").prefix(200))
        let cls = (o["changeClass"] as? String).flatMap(ChangeClass.init(rawValue:))
        switch result {
        case "live": return Event(at: at, kind: .deploy, project: name, title: L("Went live", "Live gegangen") + (detail.isEmpty ? "" : ": \(detail)"), by: by, changeClass: cls)
        case "failed": return Event(at: at, kind: .deploy, project: name, title: L("Deploy failed", "Deploy fehlgeschlagen") + (detail.isEmpty ? "" : ": \(detail)"), by: by, failed: true, changeClass: cls)
        case "rollback": return Event(at: at, kind: .rollback, project: name, title: L("Rolled back", "Zurückgerollt") + (detail.isEmpty ? "" : ": \(detail)"), by: by)
        case "forced": return Event(at: at, kind: .forced, project: name, title: L("Rule overridden (--force)", "Regel übergangen (--force)") + (detail.isEmpty ? "" : ": \(detail)"), by: by)
        default: return nil
        }
    }

    /// All lists merged, newest first, for one project (nil: all), the same event once, at most <limit>.
    static func merged(_ lists: [[Event]], project: String? = nil, limit: Int = 200) -> [Event] {
        var seen = Set<String>(), out: [Event] = []
        for e in lists.joined().sorted(by: { $0.at > $1.at }) where project == nil || e.project == project {
            let key = "\(Int(e.at.timeIntervalSince1970))|\(e.kind.rawValue)|\(e.project)|\(e.title)"
            if seen.insert(key).inserted { out.append(e) }
            if out.count == limit { break }
        }
        return out
    }

    static func line(_ e: Event) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return "\(f.string(from: e.at))  \(e.project)  \(e.title)" + (e.by.map { " (\($0))" } ?? "")
    }

    // MARK: Statistics (931, 932)

    struct Month: Equatable {
        var month: String             // "2026-12"
        var changes = 0
        var byClass: [ChangeClass: Int] = [:]
        var failedByClass: [ChangeClass: Int] = [:]

        var emergencyShare: Double? { changes == 0 ? nil : Double(byClass[.emergency] ?? 0) / Double(changes) }
        /// Change failure rate of a class: failed deploys of it / its deploys; nil without any.
        func failureRate(_ c: ChangeClass) -> Double? {
            guard let n = byClass[c], n > 0 else { return nil }
            return Double(failedByClass[c] ?? 0) / Double(n)
        }
        /// The usual aim: fewer than 10 % emergency changes.
        var emergencyAboveTarget: Bool { (emergencyShare ?? 0) >= 0.10 }
    }

    /// Deploys (live and failed) with a known class, counted by month in <zone> (the team's time), oldest month first.
    static func months(_ events: [Event], zone: TimeZone) -> [Month] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        var m: [String: Month] = [:]
        for e in events where e.kind == .deploy {
            guard let c = e.changeClass else { continue }
            let d = cal.dateComponents([.year, .month], from: e.at)
            let key = String(format: "%04d-%02d", d.year ?? 0, d.month ?? 0)
            var x = m[key] ?? Month(month: key)
            x.changes += 1
            x.byClass[c, default: 0] += 1
            if e.failed { x.failedByClass[c, default: 0] += 1 }
            m[key] = x
        }
        return m.values.sorted { $0.month < $1.month }
    }

    static func says(_ m: Month) -> String {
        guard let share = m.emergencyShare else { return L("\(m.month): no classed changes", "\(m.month): keine eingeordneten Changes") }
        let pct = Int((share * 100).rounded())
        let n = m.changes
        return m.emergencyAboveTarget
            ? L("\(m.month): \(n) changes, \(pct) % emergency (aim: under 10 %)", "\(m.month): \(n) Changes, \(pct) % Notfall (Ziel: unter 10 %)")
            : L("\(m.month): \(n) changes, \(pct) % emergency", "\(m.month): \(n) Changes, \(pct) % Notfall")
    }

    // MARK: Check after going live (913)

    struct Unverified: Equatable { var project: String; var at: Date; var minutes: Int }

    /// Production deploys that went live more than <after> seconds ago (default 30 minutes, at most a day back) and whose
    /// check was not confirmed: a confirmation is a later "deploy.verified" of the same project. Oldest first.
    static func unverified(_ events: [Event], verified: [String: Date], now: Date, after: TimeInterval = 1800) -> [Unverified] {
        var newest: [String: Date] = [:]
        for e in events where e.kind == .deploy && !e.failed {
            if e.at > (newest[e.project] ?? .distantPast) { newest[e.project] = e.at }
        }
        return newest.compactMap { (p, at) -> Unverified? in
            let age = now.timeIntervalSince(at)
            guard age >= after, age <= 86_400, (verified[p] ?? .distantPast) < at else { return nil }
            return Unverified(project: p, at: at, minutes: Int(age / 60))
        }.sorted { $0.at < $1.at }
    }

    static func reminder(_ u: Unverified) -> (title: String, body: String) {
        let p = u.project, m = u.minutes
        return (L("Check \(p) after its deploy", "\(p) nach dem Deploy prüfen"),
                L("Live for \(m) min and not confirmed yet. Open it, look, then confirm the check.",
                  "Seit \(m) Min. live und noch nicht bestätigt. Öffnen, ansehen, dann die Prüfung bestätigen."))
    }
}
