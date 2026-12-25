// Deploy Center for iPhone — The further team rules of deploy-center.json (IDEEN-74 X, Nachträge), the same ones
// `deploys deploy` checks in lib/teampolicy.sh: critical alerts, a green main branch, open incidents, a deploy still
// building, staging first and its bake time, deploys a day and minutes apart, a pause after a failure, sensitive paths
// (one approval more), reverts without approval, and the file's `version`.
//
// Pure: the caller reads GitHub and the history and hands in plain inputs. An input the rule needs but that is nil
// could not be read, and the rule refuses (fail closed), as the CLI does. Nothing here starts, stops or asks for anything.

import Foundation

enum TeamPolicy {
    /// The rule version this app knows (deploy-center.json `version`). A higher one is refused: the file may hold rules
    /// the app cannot check (1414).
    static let knownVersion = 1
    static let keys = ["blockOnCriticalAlerts", "requireGreenMain", "requireNoOpenIncident", "lockWhileBuilding", "requireStaging",
                       "bakeMinutes", "maxDeploysPerDay", "minMinutesBetweenDeploys", "noDeployAfterFailureMinutes", "sensitivePaths",
                       "revertsNeedApproval", "quietDays", "escalation", "sbomUrl"]

    struct Rules: Equatable {
        var version = 1
        var blockOnCriticalAlerts = false, requireGreenMain = false, requireNoOpenIncident = false
        /// The environment that must not be building (nil: off; `true` in the file is Production).
        var lockWhileBuilding: String?
        /// The environment the same commit must be live on first (nil: off; `true` is Staging).
        var requireStaging: String?
        var bakeMinutes = 0
        var maxDeploysPerDay: Int?, minMinutesBetweenDeploys: Int?, noDeployAfterFailureMinutes: Int?
        var sensitivePaths: [String] = []
        /// true, false or "incident" (only while a SEV1 is open).
        var revertsNeedApproval = "true"
        var quietDays: [String] = []
        var escalation: [String] = []
        var sbomUrl: String?
        var problems: [String] = []
        /// Rules that need GitHub (1283, 1395, 1410, 1411, 1510).
        var needsGitHub: Bool { blockOnCriticalAlerts || requireGreenMain || requireNoOpenIncident || lockWhileBuilding != nil || requireStaging != nil }
    }

    /// Reads the rules for <project>: its entry in `projects` over the top level, as the CLI merges them.
    static func read(_ data: Data, project: String?) -> Rules {
        var r = Rules()
        guard let top = TeamFileText.object(data) else { r.problems.append(L("deploy-center.json is no JSON object.", "deploy-center.json ist kein JSON-Objekt.")); return r }
        let entry = project.flatMap { (top["projects"] as? [String: Any])?[$0] as? [String: Any] } ?? [:]
        func v(_ k: String) -> Any? { entry[k] ?? top[k] }
        func isBool(_ x: Any) -> Bool { (x as? NSNumber).map { String(cString: $0.objCType) == "c" } ?? false }
        func bool(_ k: String) -> Bool {
            guard let x = v(k) else { return false }
            if isBool(x) { return (x as? NSNumber)?.boolValue ?? false }
            r.problems.append("\(k): true or false"); return false
        }
        func int(_ k: String, _ range: ClosedRange<Int>) -> Int? {
            guard let x = v(k) else { return nil }
            if let n = x as? NSNumber, !isBool(n), n.doubleValue == n.doubleValue.rounded(), range.contains(n.intValue) { return n.intValue }
            r.problems.append("\(k): a whole number from \(range.lowerBound) to \(range.upperBound)"); return nil
        }
        func env(_ k: String, _ def: String) -> String? {
            guard let x = v(k) else { return nil }
            if isBool(x) { return (x as? NSNumber)?.boolValue == true ? def : nil }
            if let s = x as? String, !s.isEmpty { return s }
            r.problems.append("\(k): true, false or an environment name"); return nil
        }
        func strings(_ k: String) -> [String] {
            guard let x = v(k) else { return [] }
            if let l = x as? [String] { return l }
            r.problems.append("\(k): a list of texts"); return []
        }
        if let x = top["version"] {
            if let n = x as? NSNumber, !isBool(n), n.intValue >= 1 { r.version = n.intValue } else { r.problems.append("version: a whole number from 1"); r.version = Int.max }
        }
        r.blockOnCriticalAlerts = bool("blockOnCriticalAlerts")
        r.requireGreenMain = bool("requireGreenMain")
        r.requireNoOpenIncident = bool("requireNoOpenIncident")
        r.lockWhileBuilding = env("lockWhileBuilding", "Production")
        r.requireStaging = env("requireStaging", "Staging")
        r.bakeMinutes = int("bakeMinutes", 1...10080) ?? 0
        r.maxDeploysPerDay = int("maxDeploysPerDay", 1...1000)
        r.minMinutesBetweenDeploys = int("minMinutesBetweenDeploys", 1...10080)
        r.noDeployAfterFailureMinutes = int("noDeployAfterFailureMinutes", 1...1440)
        r.sensitivePaths = strings("sensitivePaths")
        if let x = v("revertsNeedApproval") {
            if isBool(x) { r.revertsNeedApproval = (x as? NSNumber)?.boolValue == true ? "true" : "false" }
            else if (x as? String) == "incident" { r.revertsNeedApproval = "incident" }
            else { r.problems.append("revertsNeedApproval: true, false or \"incident\"") }
        }
        r.quietDays = strings("quietDays").filter { day in
            let ok = day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
            if !ok { r.problems.append("quietDays: \(day) is not YYYY-MM-DD") }
            return ok
        }
        r.escalation = strings("escalation")
        if let s = v("sbomUrl") {
            if let u = s as? String, u.hasPrefix("https://") { r.sbomUrl = u } else { r.problems.append("sbomUrl: an https:// address") }
        }
        return r
    }

    /// The rules of the file that hold a production deploy back and that only a Mac checks, so the iPhone does not
    /// deploy. quietDays are freezes (TeamRules), escalation and sbomUrl refuse nothing, and revertsNeedApproval only
    /// lifts an approval the iPhone keeps asking for.
    static func macOnly(_ data: Data, project: String) -> [String] {
        let r = read(data, project: project)
        // Two the iPhone reads nowhere else; the project's entry over the top one.
        let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let entry = (top["projects"] as? [String: Any])?[project] as? [String: Any] ?? [:]
        let cooldown = ((entry["cooldownMinutes"] ?? top["cooldownMinutes"]) as? NSNumber)?.doubleValue ?? 0
        let comment = (entry["approvalComment"] ?? top["approvalComment"]) as? Bool == true
        // Only the CLI reads these two (lib/teampolicy.sh); the project's entry over the top one.
        let label = (entry["requireLabel"] ?? top["requireLabel"]) as? String ?? ""
        let preview = (entry["requirePreviewWhenRed"] ?? top["requirePreviewWhenRed"]) as? Bool == true
        let held: [(name: String, on: Bool)] = [("version", r.version > knownVersion), ("blockOnCriticalAlerts", r.blockOnCriticalAlerts),
                ("requireGreenMain", r.requireGreenMain), ("requireNoOpenIncident", r.requireNoOpenIncident),
                ("lockWhileBuilding", r.lockWhileBuilding != nil), ("requireStaging", r.requireStaging != nil),
                ("maxDeploysPerDay", r.maxDeploysPerDay != nil), ("minMinutesBetweenDeploys", r.minMinutesBetweenDeploys != nil),
                ("noDeployAfterFailureMinutes", r.noDeployAfterFailureMinutes != nil), ("sensitivePaths", !r.sensitivePaths.isEmpty),
                ("requireCodeOwner", readExtras(data, project: project).requireCodeOwner),
                ("cooldownMinutes", cooldown >= 1), ("approvalComment", comment),
                ("requireLabel", !label.isEmpty), ("requirePreviewWhenRed", preview)]
        return held.filter { $0.on }.map { $0.name }
    }

    // MARK: Paths and commits

    /// A CODEOWNERS-like glob as a regex (1297), the same as TEAM_GLOB_JQ: "/x" is anchored at the root, "x" matches at
    /// any depth, "dir/" is everything below dir, "**" crosses folders, "*" and "?" do not.
    static func globPattern(_ g: String) -> String {
        let root = g.hasPrefix("/")
        var s = root ? String(g.dropFirst()) : g
        let dir = s.hasSuffix("/")
        while s.hasSuffix("/") { s.removeLast() }
        var body = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "*" {
                let n = s.index(after: i)
                if n < s.endIndex, s[n] == "*" {
                    let after = s.index(after: n)
                    if after < s.endIndex, s[after] == "/" { body += "(.*/)?"; i = s.index(after: after); continue }
                    body += ".*"; i = after; continue
                }
                body += "[^/]*"
            } else if c == "?" { body += "[^/]" }
            else if ".+^$|()[]{}\\".contains(c) { body += "\\" + String(c) }
            else { body.append(c) }
            i = s.index(after: i)
        }
        return (root || s.contains("/") ? "^" : "^(.*/)?") + body + (dir ? "/.*$" : "(/.*)?$")
    }

    /// The paths any glob matches, sorted and without repeats (team_paths_match).
    static func matching(_ globs: [String], _ paths: [String]) -> [String] {
        let res = globs.compactMap { try? NSRegularExpression(pattern: globPattern($0)) }
        return Array(Set(paths.filter { p in res.contains { $0.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)) != nil } })).sorted()
    }

    /// Git's revert message: `Revert "…"` or `This reverts commit <sha>` (1468, team_is_revert).
    static func isRevert(_ message: String) -> Bool {
        message.hasPrefix("Revert \"") || message.range(of: #"This reverts commit [0-9a-f]{7,40}"#, options: .regularExpression) != nil
    }

    // MARK: History

    struct Run: Equatable {
        var at: Date
        /// live, forced, other (a start), failed, rollback ...
        var result: String
        var started = true
        var id: String?
    }

    struct Counts: Equatable { var today = 0; var lastStart: Date?; var lastFailure: Date? }

    /// Starts today (UTC, one per deploy id), the last start and the last failure (team_journal_counts, 1407).
    static func counts(_ runs: [Run], now: Date) -> Counts {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let starts = runs.filter { $0.started && ["live", "forced", "other"].contains($0.result) }
        var ids = Set<String>()
        for s in starts where cal.isDate(s.at, inSameDayAs: now) { ids.insert(s.id ?? String(s.at.timeIntervalSince1970)) }
        return Counts(today: ids.count, lastStart: starts.map(\.at).max(), lastFailure: runs.filter { $0.result == "failed" }.map(\.at).max())
    }

    // MARK: Deciding

    struct Deployment: Equatable {
        /// success, failure, error, in_progress, queued, pending, none
        var state: String
        var at: Date?
        var creator: String?
        var building: Bool { ["queued", "in_progress", "pending"].contains(state) }
    }

    struct Incident: Equatable { var number: Int; var title: String; var sev: Int? }

    /// What the caller read. nil: could not be read (a rule that needs it refuses).
    struct Inputs {
        var rollback = false
        var runs: [Run] = []
        var criticalAlerts: Int?
        var mainState: String?          // green, red, pending, none
        var incidents: [Incident]?
        var building: Deployment?       // of lockWhileBuilding's environment
        var staging: Deployment?        // of requireStaging's environment, for this sha
        var sha = ""
        var headMessage: String?
        var changedPaths: [String]?
        var need = 0
        /// A staging deploy older than this many hours does not count (1396; 0: any age).
        var stagingMaxHours = 0
    }

    struct Refusal: Equatable { var rule: String; var why: String }

    struct Result: Equatable {
        var refusals: [Refusal] = []
        var need = 0
        var notes: [String] = []
        /// The first time a refusal may lift by itself (1434): a pause or bake time ending.
        var recheckAt: Date?
        var allowed: Bool { refusals.isEmpty }
    }

    static func sevOne(_ list: [Incident]?) -> Bool { (list ?? []).contains { ($0.sev ?? 9) <= 1 } }

    static func evaluate(_ r: Rules, _ i: Inputs, now: Date) -> Result {
        var out = Result(need: i.need)
        func refuse(_ rule: String, _ en: String, _ de: String) { out.refusals.append(Refusal(rule: rule, why: L(en, de))) }
        func later(_ d: Date) { out.recheckAt = min(out.recheckAt ?? d, d) }
        if r.version > knownVersion {
            refuse("version", "deploy-center.json says version \(r.version), this app knows \(knownVersion). Update the app.",
                   "deploy-center.json nennt Version \(r.version), diese App kennt \(knownVersion). Bitte die App aktualisieren.")
            return out
        }
        if !r.problems.isEmpty { refuse("file", "deploy-center.json has errors.", "deploy-center.json hat Fehler."); return out }
        let c = counts(i.runs, now: now)
        if let lim = r.maxDeploysPerDay, c.today >= lim {
            refuse("maxDeploysPerDay", "\(c.today) deploys today already (at most \(lim) a day, UTC).", "Heute schon \(c.today) Deploys (höchstens \(lim) am Tag, UTC).")
        }
        if let lim = r.minMinutesBetweenDeploys, let last = c.lastStart {
            let ago = Int(now.timeIntervalSince(last) / 60)
            if ago < lim {
                refuse("minMinutesBetweenDeploys", "The last deploy started \(ago) min ago (at least \(lim) min apart).", "Der letzte Deploy startete vor \(ago) min (mindestens \(lim) min Abstand).")
                later(last.addingTimeInterval(Double(lim * 60)))
            }
        }
        if let lim = r.noDeployAfterFailureMinutes, let f = c.lastFailure, !i.rollback {
            let ago = Int(now.timeIntervalSince(f) / 60)
            if ago < lim {
                refuse("noDeployAfterFailureMinutes", "A deploy failed \(ago) min ago (a pause of \(lim) min after a failure).", "Ein Deploy schlug vor \(ago) min fehl (\(lim) min Pause nach einem Fehler).")
                later(f.addingTimeInterval(Double(lim * 60)))
            }
        }
        if r.requireNoOpenIncident {
            if let l = i.incidents {
                if !l.isEmpty {
                    let t = l.map { "#\($0.number) \($0.title)" }.joined(separator: "; ")
                    refuse("requireNoOpenIncident", "An incident is open: \(t).", "Ein Vorfall ist offen: \(t).")
                }
            } else { refuse("requireNoOpenIncident", "The open incidents could not be read.", "Die offenen Vorfälle ließen sich nicht lesen.") }
        }
        if r.blockOnCriticalAlerts {
            switch i.criticalAlerts {
            case nil: refuse("blockOnCriticalAlerts", "The Dependabot alerts could not be read.", "Die Dependabot-Alerts ließen sich nicht lesen.")
            case let n? where n > 0: refuse("blockOnCriticalAlerts", "\(n) critical Dependabot alert(s) open.", "\(n) kritische(r) Dependabot-Alert(s) offen.")
            default: break
            }
        }
        if r.requireGreenMain {
            switch i.mainState {
            case "green", "none": break
            case "red": refuse("requireGreenMain", "The checks of the main branch failed.", "Die Prüfungen des Hauptzweigs sind fehlgeschlagen.")
            case "pending": refuse("requireGreenMain", "The checks of the main branch are still running.", "Die Prüfungen des Hauptzweigs laufen noch.")
            default: refuse("requireGreenMain", "The checks of the main branch could not be read.", "Die Prüfungen des Hauptzweigs ließen sich nicht lesen.")
            }
        }
        if let env = r.lockWhileBuilding {
            if let b = i.building {
                if b.building {
                    let by = b.creator.map { " (\($0))" } ?? ""
                    refuse("lockWhileBuilding", "A \(env) deploy is still building\(by).", "Ein \(env)-Deploy baut noch\(by).")
                }
            } else { refuse("lockWhileBuilding", "The deployments could not be read.", "Die Deployments ließen sich nicht lesen.") }
        }
        if let env = r.requireStaging {
            let short = String(i.sha.prefix(7))
            switch stagingProof(i.staging, maxHours: i.stagingMaxHours, now: now) {
            case .unreadable: refuse("requireStaging", "The \(env) deployments could not be read.", "Die \(env)-Deployments ließen sich nicht lesen.")
            case .missing(let st): refuse("requireStaging", "\(short) has no successful \(env) deploy yet (\(st)).", "\(short) hat noch keinen erfolgreichen \(env)-Deploy (\(st)).")
            case .tooOld(let h): refuse("requireStaging", "\(short) was on \(env) \(h) h ago, longer than \(i.stagingMaxHours) h.", "\(short) war vor \(h) h auf \(env), länger als \(i.stagingMaxHours) h.")
            case .proven(let at):
                if r.bakeMinutes > 0, let at = at {
                    let ago = Int(now.timeIntervalSince(at) / 60)
                    if ago < r.bakeMinutes {
                        refuse("bakeMinutes", "\(short) is on \(env) since \(ago) min; it bakes \(r.bakeMinutes) min first.", "\(short) ist seit \(ago) min auf \(env); es ruht erst \(r.bakeMinutes) min.")
                        later(at.addingTimeInterval(Double(r.bakeMinutes * 60)))
                    }
                }
            }
        }
        if i.need > 0, let msg = i.headMessage, isRevert(msg), r.revertsNeedApproval == "false" || (r.revertsNeedApproval == "incident" && sevOne(i.incidents)) {
            out.need = 0
            out.notes.append(L("A revert: it needs no approval (revertsNeedApproval).", "Ein Revert: Er braucht keine Freigabe (revertsNeedApproval)."))
            return out
        }
        if !r.sensitivePaths.isEmpty, let paths = i.changedPaths {
            let hit = matching(r.sensitivePaths, paths)
            if !hit.isEmpty {
                out.need = i.need + 1
                out.notes.append(L("Sensitive paths changed (\(hit.prefix(3).joined(separator: ", "))): one approval more.",
                                   "Sensible Pfade geändert (\(hit.prefix(3).joined(separator: ", "))): eine Freigabe mehr."))
            }
        }
        return out
    }

    enum Proof: Equatable { case unreadable, missing(String), tooOld(Int), proven(Date?) }

    /// Is this sha proven on staging: success, and not older than maxHours (0: any age) (1396)?
    static func stagingProof(_ d: Deployment?, maxHours: Int, now: Date) -> Proof {
        guard let d = d else { return .unreadable }
        guard d.state == "success" else { return .missing(d.state) }
        if maxHours > 0, let at = d.at {
            let h = Int(now.timeIntervalSince(at) / 3600)
            if h >= maxHours { return .tooOld(h) }
        }
        return .proven(d.at)
    }

    /// Approvals are waived during an open SEV1: for a rollback always, for a revert when the file allows it (1470).
    static func approvalWaived(rollback: Bool, revert: Bool, rules r: Rules, incidents: [Incident]?) -> Bool {
        guard sevOne(incidents) else { return revert && r.revertsNeedApproval == "false" }
        return rollback || (revert && r.revertsNeedApproval != "true")
    }

    /// The line "on staging since 2 h, no errors" for the detail (1397).
    static func stagingLine(_ d: Deployment?, env: String, failedSince: Bool, now: Date) -> String? {
        guard let d = d, d.state == "success", let at = d.at else { return nil }
        let m = max(0, Int(now.timeIntervalSince(at) / 60))
        let span = m < 120 ? "\(m) min" : "\(m / 60) h"
        return failedSince ? L("On \(env) for \(span), with errors since.", "Seit \(span) auf \(env), seitdem mit Fehlern.")
                           : L("On \(env) for \(span), without errors.", "Seit \(span) auf \(env), ohne Fehler.")
    }
}
