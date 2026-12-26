// Deploy Center for iPhone — The team rules of deploy-center.json, read the way `deploys` reads them (lib/team.sh,
// docs/TEAM.md): observers, a shared freeze, a shared deploy window and the two-person rule (approvals). The Mac checks
// them before every production deploy; this is the same check for the phone, as pure logic (no UIKit, no network), so
// ios/Tests can run it. The answers of GitHub (reviews, labels, label events, who may push) are handed in; nothing here
// asks for them, and nothing here starts or changes a deploy.
//
// Fail closed: a file that cannot be read, a value of the wrong type, an unknown time zone or approvals that cannot be
// checked refuse the deploy and say why. Previews need no approval, as on the Mac.

import Foundation

enum TeamRules {
    /// The largest file read (the CLI reads any size; a team file is a few KB).
    static let maxBytes = 256 * 1024
    static let fileNames = ["deploy-center.json", ".deploy-center.json"]

    /// Where the team file of a project is read: the central repo (managed teamFileRepo, as `deploys` reads
    /// DEPLOYS_TEAM_FILE_REPO) at its root for every project, else the project's repository and folder; nil: nowhere.
    static func place(central: String?, repo: String?, rootDirectory: String?) -> (repo: String, folder: String?)? {
        if let central { return (central, nil) }
        return repo.map { ($0, rootDirectory) }
    }

    struct Freeze: Equatable {
        var from: String
        var to: String
        var reason: String?
        var tz: String?
    }

    struct Window: Equatable {
        var days: [String]?
        var from: String?
        var to: String?
        var tz: String?
        var dates: [String]?
    }

    struct Observer: Equatable {
        var login: String
        /// "2026-12-31" (counts until that day ends, UTC) or a full ISO time; nil: always.
        var until: String?
    }

    struct Entry: Equatable {
        var approvals: Int?
        var approvalsByDay: ByDay?
        var approvalsValidHours: Int?
        /// approvalsFromGroups: the approvals must come from this many different groups of approverGroups.
        var approvalsFromGroups: Int?
        var freeze: [Freeze] = []
        var window: [Window]?
        var ignored = false
        var iphone: Phone?
        var blockOnChangesRequested: Bool?
        var dismissStale: Bool?
        var membersOnly: Bool?
        /// freezeExempt (only in a project's entry): the freeze at the top of the same file does not hold for it.
        var freezeExempt: Bool?
        /// requireRollbackPlan: -1 for false (a project may lower its file's default), 0 for true (any age), else days.
        var requireRollbackPlan: Int?
    }

    /// "iphone" in deploy-center.json: what this app may do. allowDeploy false: no production deploy from the phone;
    /// hours: production deploys from the phone only inside them. Deploys on a Mac do not read it.
    struct Phone: Equatable {
        var allowDeploy: Bool?
        var hours: [Window]?
        /// false: no rollback from the phone either (default true: the way back stays open).
        var allowRollback: Bool?
        /// true: Face ID or Touch ID only, not the device passcode.
        var biometricsOnly: Bool?
        /// At most this many projects in one bulk deploy from the phone.
        var maxBulk: Int?
        /// How often a day the phone may break the glass (deploy through a freeze or a closed window with a reason); 0: never.
        var breakGlassPerDay: Int?
        /// A deploy from the phone needs at least this many approvals (the higher of this and approvals).
        var approvals: Int?
        static let keys = ["allowDeploy", "hours", "allowRollback", "biometricsOnly", "maxBulk", "breakGlassPerDay", "approvals"]
    }

    /// "approvalsByDay": more approvals on some weekdays ({"fri": 2, "tz": "Europe/Berlin"}), the day read in tz (default UTC).
    struct ByDay: Equatable {
        var counts: [String: Int] = [:]
        var tz: String?
        static let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    }

    struct File: Equatable {
        var defaults = Entry()
        var projects: [String: Entry] = [:]
        var observers: [Observer] = []
        /// "approverGroups" (top level only): group name to logins, for approvalsFromGroups.
        var approverGroups: [String: [String]] = [:]
        /// "changeNoteTemplate": the team's format of a change note (ChangeNote.fill); nil: the default.
        var changeNoteTemplate: String?
        /// What is wrong in the file. Any problem refuses a production deploy until the file is fixed.
        var problems: [String] = []
    }

    /// The rules for one project: the file's defaults, then its entry for the project.
    struct Rules: Equatable {
        var approvals = 0
        var approvalsByDay: ByDay?
        /// iphone.approvals: the phone asks for at least this many.
        var phoneApprovals: Int?
        var approvalsValidHours: Int?
        /// approvalsFromGroups and the groups it counts (lib/team-approvals.sh team_groups); 0: off.
        var approvalsFromGroups = 0
        var approverGroups: [String: [String]] = [:]
        var freeze: [Freeze] = []
        var window: [Window]?
        var ignored = false
        var observers: [Observer] = []
        var problems: [String] = []
        /// blockOnChangesRequested: a person who may push and asks for changes holds the deploy back.
        var blockOnChangesRequested = false
        /// dismissStale: an approval counts only for the newest commit of its pull request.
        var dismissStale = false
        /// membersOnly: only members of the repository's organization approve (OWNER or MEMBER).
        var membersOnly = false
        /// From "iphone": false refuses a production deploy from this phone; hours limit when it may happen.
        var phoneDeploy = true
        var phoneHours: [Window]?
        /// requireRollbackPlan: a production deploy needs a successful one before it to roll back to (lib/team.sh).
        var requireRollbackPlan = false
        /// …at most that many days old; nil: any age.
        var rollbackMaxDays: Int?
        var phoneRollback = true
        var phoneBiometricsOnly = false
        var phoneMaxBulk: Int?
        var phoneBreakGlassPerDay: Int?
    }

    // MARK: Reading the file

    static func parse(_ data: Data) -> File {
        var f = File()
        guard data.count <= maxBytes else { f.problems.append("the file is larger than \(maxBytes / 1024) KB"); return f }
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }   // a BOM from a Windows editor
        guard let any = try? JSONSerialization.jsonObject(with: bytes), let top = any as? [String: Any] else {
            f.problems.append("not a JSON object"); return f
        }
        f.defaults = entry(top, at: "", problems: &f.problems)
        if let p = top["projects"] {
            if let projects = p as? [String: Any] {
                for (name, value) in projects.sorted(by: { $0.key < $1.key }) {   // sorted: the problems come in the same order every time
                    guard let o = value as? [String: Any] else { f.problems.append("projects.\(name): must be an object"); continue }
                    f.projects[name] = entry(o, at: "projects.\(name).", problems: &f.problems)
                }
            } else { f.problems.append("projects: must be an object") }
        }
        if let i = top["ignored"] {
            if let list = i as? [Any], list.allSatisfy({ $0 is String }) {
                for case let n as String in list { f.projects[n, default: Entry()].ignored = true }
            } else { f.problems.append("ignored: must be a list of names") }
        }
        if let g = top["approverGroups"] {
            if let d = g as? [String: Any] {
                for (name, v) in d.sorted(by: { $0.key < $1.key }) {
                    guard let list = v as? [Any] else { f.problems.append("approverGroups.\(name): must be a list"); continue }
                    var logins: [String] = []
                    for item in list {
                        if let s = item as? String, s.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil || isTeamName(s) { logins.append(s) }
                        else { f.problems.append("approverGroups.\(name): \(item) is not a GitHub login or @org/team") }
                    }
                    f.approverGroups[name] = logins
                }
                // One person, one group: someone in two groups would cover both alone.
                var seen: [String: String] = [:]
                for (name, logins) in f.approverGroups.sorted(by: { $0.key < $1.key }) {
                    for l in Set(logins.map { $0.lowercased() }).sorted() {
                        if let other = seen[l] { f.problems.append("approverGroups: \(l) is in \(other) and \(name); a person belongs to one group") }
                        else { seen[l] = name }
                    }
                }
            } else { f.problems.append("approverGroups: must be an object") }
        }
        if let t = top["changeNoteTemplate"] {
            if let s = t as? String, !s.isEmpty, s.utf8.count <= 4096 { f.changeNoteTemplate = s }
            else { f.problems.append("changeNoteTemplate: a text of at most 4096 bytes") }
        }
        if let o = top["observers"] {
            if let list = o as? [Any] {
                for item in list {
                    if let s = item as? String, !s.isEmpty { f.observers.append(Observer(login: s)) }
                    else if let d = item as? [String: Any], let s = d["login"] as? String, !s.isEmpty {
                        f.observers.append(Observer(login: s, until: d["until"].map { "\($0)" }))
                    } else { f.problems.append("observers: each must be a login or {\"login\", \"until\"}") }
                }
                for o in f.observers where o.login.hasPrefix("@") && !isTeamName(o.login) {
                    f.problems.append("observers: \"\(o.login)\" is not an @org/team")
                }
            } else { f.problems.append("observers: must be a list") }
        }
        return f
    }

    private static func int(_ v: Any?, _ range: ClosedRange<Int>, _ name: String, problems: inout [String]) -> Int? {
        guard let v else { return nil }
        // JSONSerialization gives NSNumber; a Bool is an NSNumber too and must not read as 0 or 1.
        if let n = v as? NSNumber, String(cString: n.objCType) != "c", n.doubleValue == n.doubleValue.rounded(),
           range.contains(n.intValue) { return n.intValue }
        problems.append("\(name): must be a whole number from \(range.lowerBound) to \(range.upperBound)")
        return nil
    }

    private static func oneOrList(_ v: Any) -> [[String: Any]]? {
        if let o = v as? [String: Any] { return [o] }
        if let l = v as? [Any] { let objects = l.compactMap { $0 as? [String: Any] }; return objects.count == l.count ? objects : nil }
        return nil
    }

    private static func entry(_ o: [String: Any], at: String, problems: inout [String]) -> Entry {
        var e = Entry()
        e.approvals = int(o["approvals"], 0...10, at + "approvals", problems: &problems)
        e.approvalsValidHours = int(o["approvalsValidHours"], 1...1_000_000, at + "approvalsValidHours", problems: &problems)
        e.approvalsFromGroups = int(o["approvalsFromGroups"], 0...10, at + "approvalsFromGroups", problems: &problems)
        if let b = o["approvalsByDay"] {
            if let d = b as? [String: Any] {
                var by = ByDay()
                for k in d.keys.sorted() {
                    if k == "tz" {
                        if let z = d[k] as? String, !z.isEmpty, TimeZone(identifier: z) != nil { by.tz = z }
                        else { problems.append(at + "approvalsByDay.tz: a known time zone such as Europe/Berlin") }
                    } else if ByDay.days.contains(k) {
                        if let n = int(d[k], 0...10, at + "approvalsByDay." + k, problems: &problems) { by.counts[k] = n }
                    } else { problems.append("\(at)approvalsByDay.\(k): unknown key") }
                }
                e.approvalsByDay = by
            } else { problems.append(at + "approvalsByDay: must be an object") }
        }
        if let z = o["freeze"] {
            if let list = oneOrList(z) {
                for (i, d) in list.enumerated() {
                    if d["holidays"] != nil {
                        guard Set(d.keys).isSubset(of: ["holidays", "reason", "tz"]), let spec = d["holidays"] as? String, d["tz"] == nil || d["tz"] is String,
                              d["reason"] == nil || d["reason"] is String, let days = Holidays.freezeDays(spec, now: Date()) else {
                            problems.append("\(at)freeze[\(i)].holidays: DE, DE-<Land> such as DE-BY, AT, CH or US (with reason and tz, both text, only)"); continue
                        }
                        for day in days { e.freeze.append(Freeze(from: day.date, to: day.date, reason: d["reason"] as? String ?? day.name, tz: d["tz"] as? String)) }
                        continue
                    }
                    guard let from = d["from"] as? String, isStamp(from), let to = d["to"] as? String, isStamp(to) else {
                        problems.append("\(at)freeze[\(i)]: from and to are needed, as YYYY-MM-DD or YYYY-MM-DD HH:MM"); continue
                    }
                    e.freeze.append(Freeze(from: from, to: to, reason: d["reason"] as? String, tz: d["tz"] as? String))
                }
            } else { problems.append("\(at)freeze: must be an object or a list of objects") }
        }
        // A quiet day is a freeze of that whole day, as the CLI reads it (lib/team.sh).
        if let q = o["quietDays"] {
            let days = q as? [String]
            if days?.allSatisfy({ $0.count == 10 && isStamp($0) }) != true { problems.append(at + "quietDays: a list of dates as YYYY-MM-DD") }
            for d in days ?? [] where d.count == 10 && isStamp(d) { e.freeze.append(Freeze(from: d, to: d, reason: L("quiet day", "Ruhetag"), tz: nil)) }
        }
        if let b = o["blockOnChangesRequested"] {
            if let n = b as? NSNumber, String(cString: n.objCType) == "c" { e.blockOnChangesRequested = n.boolValue }
            else if let v = b as? Bool { e.blockOnChangesRequested = v }
            else { problems.append(at + "blockOnChangesRequested: true or false") }
        }
        if let b = o["dismissStale"] {
            if let n = b as? NSNumber, String(cString: n.objCType) == "c" { e.dismissStale = n.boolValue }
            else if let v = b as? Bool { e.dismissStale = v }
            else { problems.append(at + "dismissStale: true or false") }
        }
        if let b = o["membersOnly"] {
            if let n = b as? NSNumber, String(cString: n.objCType) == "c" { e.membersOnly = n.boolValue }
            else if let v = b as? Bool { e.membersOnly = v }
            else { problems.append(at + "membersOnly: true or false") }
        }
        if let r = o["requireRollbackPlan"] {
            if let n = r as? NSNumber, String(cString: n.objCType) == "c" { e.requireRollbackPlan = n.boolValue ? 0 : -1 }
            else if let b = r as? Bool { e.requireRollbackPlan = b ? 0 : -1 }
            // A wrong value asks for a way back of any age (fail closed) and is a problem of the file.
            else { e.requireRollbackPlan = int(r, 1...3650, at + "requireRollbackPlan", problems: &problems) ?? 0 }
        }
        if !at.isEmpty, let x = o["freezeExempt"] {
            if let n = x as? NSNumber, String(cString: n.objCType) == "c" { e.freezeExempt = n.boolValue }
            else if let b = x as? Bool { e.freezeExempt = b }
            else { problems.append(at + "freezeExempt: true or false") }
        }
        if let w = o["window"] { e.window = windows(w, at: at + "window", problems: &problems) }
        if let i = o["iphone"] {
            if let d = i as? [String: Any] {
                var ph = Phone()
                for k in d.keys.sorted() where !Phone.keys.contains(k) { problems.append("\(at)iphone.\(k): unknown key") }
                func flag(_ k: String) -> Bool? {
                    guard let a = d[k] else { return nil }
                    // Only true or false: a number would bridge to Bool (0 as false), so the type is asked first.
                    if type(of: a) == Bool.self, let b = a as? Bool { return b }
                    if let n = a as? NSNumber, String(cString: n.objCType) == "c" { return n.boolValue }
                    problems.append("\(at)iphone.\(k): true or false"); return nil
                }
                ph.allowDeploy = flag("allowDeploy")
                ph.allowRollback = flag("allowRollback")
                ph.biometricsOnly = flag("biometricsOnly")
                ph.maxBulk = int(d["maxBulk"], 1...100, at + "iphone.maxBulk", problems: &problems)
                ph.breakGlassPerDay = int(d["breakGlassPerDay"], 0...10, at + "iphone.breakGlassPerDay", problems: &problems)
                ph.approvals = int(d["approvals"], 0...10, at + "iphone.approvals", problems: &problems)
                if let h = d["hours"] { ph.hours = windows(h, at: at + "iphone.hours", problems: &problems) }
                e.iphone = ph
            } else { problems.append("\(at)iphone: must be an object") }
        }
        // At the top "ignored" is the list of names (read in parse), under a project it is true or false.
        if !at.isEmpty, let i = o["ignored"] { if let b = i as? Bool { e.ignored = b } else { problems.append(at + "ignored: must be true or false") } }
        return e
    }

    private static func windows(_ w: Any, at: String, problems: inout [String]) -> [Window]? {
        guard let list = oneOrList(w) else { problems.append("\(at): must be an object or a list of objects"); return nil }
        var ws: [Window] = []
        for (i, d) in list.enumerated() {
            let days = d["days"] as? [String], from = d["from"] as? String, to = d["to"] as? String
            let known = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
            if (d["days"] != nil && (days == nil || !days!.allSatisfy { known.contains($0.lowercased()) }))
                || (d["from"] != nil && (from == nil || minutes(from!) == nil))
                || (d["to"] != nil && (to == nil || minutes(to!) == nil)) {
                problems.append("\(at)[\(i)]: days are mon … sun, from and to are HH:MM"); continue
            }
            ws.append(Window(days: days, from: from, to: to, tz: d["tz"] as? String, dates: d["dates"] as? [String]))
        }
        return ws
    }

    static func isStamp(_ s: String) -> Bool {
        s.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}([ T]([01][0-9]|2[0-3]):[0-5][0-9])?$"#, options: .regularExpression) != nil
    }

    static func minutes(_ hm: String) -> Int? {
        let p = hm.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...24).contains(h), (0...59).contains(m), h * 60 + m <= 1440 else { return nil }
        return h * 60 + m
    }

    /// The rules for <project>. A freeze adds up (the defaults' and the project's both close); the rest of the
    /// project's entry replaces the default.
    static func rules(for project: String, in f: File) -> Rules {
        var r = Rules()
        let p = f.projects[project]
        r.approvals = p?.approvals ?? f.defaults.approvals ?? 0
        r.approvalsValidHours = p?.approvalsValidHours ?? f.defaults.approvalsValidHours
        r.approvalsByDay = p?.approvalsByDay ?? f.defaults.approvalsByDay
        r.phoneApprovals = p?.iphone?.approvals ?? f.defaults.iphone?.approvals
        r.freeze = (p?.freezeExempt == true ? [] : f.defaults.freeze) + (p?.freeze ?? [])
        r.window = p?.window ?? f.defaults.window
        r.ignored = p?.ignored ?? false
        r.observers = f.observers
        r.problems = f.problems
        r.approvalsFromGroups = p?.approvalsFromGroups ?? f.defaults.approvalsFromGroups ?? 0
        r.approverGroups = f.approverGroups
        if r.approvalsFromGroups > f.approverGroups.count {
            // As the CLI: more groups than the file names can never be met, so the deploy stays shut.
            r.problems.append("approvalsFromGroups is \(r.approvalsFromGroups), but approverGroups names \(f.approverGroups.count) group(s)")
        }
        r.blockOnChangesRequested = p?.blockOnChangesRequested ?? f.defaults.blockOnChangesRequested ?? false
        r.dismissStale = p?.dismissStale ?? f.defaults.dismissStale ?? false
        r.membersOnly = p?.membersOnly ?? f.defaults.membersOnly ?? false
        r.phoneDeploy = p?.iphone?.allowDeploy ?? f.defaults.iphone?.allowDeploy ?? true
        r.phoneHours = p?.iphone?.hours ?? f.defaults.iphone?.hours
        let need = p?.requireRollbackPlan ?? f.defaults.requireRollbackPlan ?? -1
        r.requireRollbackPlan = need >= 0
        r.rollbackMaxDays = need > 0 ? need : nil
        r.phoneRollback = p?.iphone?.allowRollback ?? f.defaults.iphone?.allowRollback ?? true
        r.phoneBiometricsOnly = p?.iphone?.biometricsOnly ?? f.defaults.iphone?.biometricsOnly ?? false
        r.phoneMaxBulk = p?.iphone?.maxBulk ?? f.defaults.iphone?.maxBulk
        r.phoneBreakGlassPerDay = p?.iphone?.breakGlassPerDay ?? f.defaults.iphone?.breakGlassPerDay
        return r
    }

    /// requireRollbackPlan: nil when there is a way back (or none is asked for), else why not. <lastLive>: the newest
    /// successful production deploy of the project (live or rollback), as the history says.
    static func rollbackMissing(_ r: Rules, lastLive: Date?, now: Date) -> String? {
        guard r.requireRollbackPlan else { return nil }
        if let t = lastLive, r.rollbackMaxDays.map({ t >= now.addingTimeInterval(-Double($0) * 86400) }) ?? true { return nil }
        return "no successful production deploy in the history to roll back to" + (r.rollbackMaxDays.map { " from the last \($0) days" } ?? "")
    }

    /// How many approvals a deploy needs at <now> (ideas 74 items 217, 236, 237): approvals, raised by approvalsByDay on
    /// its day and, from the phone, by iphone.approvals. Never lower than approvals. A zone that cannot be read was
    /// already a problem of the file (which shuts the deploy); here it reads as UTC.
    static func approvalsNeeded(_ r: Rules, now: Date, onPhone: Bool) -> Int {
        var need = r.approvals
        if let by = r.approvalsByDay {
            let zone = TimeZone(identifier: by.tz ?? "UTC") ?? TimeZone(identifier: "UTC")!
            need = max(need, by.counts[parts(now, zone).day] ?? 0)
        }
        if onPhone { need = max(need, r.phoneApprovals ?? 0) }
        return need
    }

    // MARK: Clock

    /// "YYYY-MM-DD", "HH:MM" and "mon" … "sun" of <now> in <zone>.
    static func parts(_ now: Date, _ zone: TimeZone) -> (date: String, time: String, day: String) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: now)
        let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        return (String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!), String(format: "%02d:%02d", c.hour!, c.minute!), days[(c.weekday! - 1) % 7])
    }

    static func zone(_ id: String?, local: TimeZone) -> TimeZone? {
        guard let id, !id.isEmpty else { return local }
        return TimeZone(identifier: id)
    }

    // MARK: GitHub teams in "observers" and "approverGroups"

    /// "@org/slug" (lowercased) → the logins in it (lowercased). A team that is missing could not be read.
    typealias Members = [String: [String]]

    static func isTeamName(_ s: String) -> Bool { s.range(of: "^@[A-Za-z0-9-]+/[A-Za-z0-9_-]+$", options: .regularExpression) != nil }

    /// The teams whose members a decision under <r> needs.
    static func teamsNamed(_ r: Rules) -> [String] {
        let names = r.observers.map(\.login) + r.approverGroups.values.flatMap { $0 }
        return Set(names.filter(isTeamName).map { $0.lowercased() }).sorted()
    }

    // MARK: Observers

    static func isObserver(_ login: String, _ observers: [Observer], now: Date, members: Members = [:]) -> Bool {
        observers.contains { o in
            let name = o.login.lowercased()
            // A team that could not be read counts as if the login were in it: nobody can tell that it is not.
            let named = name.hasPrefix("@") ? members[name]?.contains(login.lowercased()) ?? true : name == login.lowercased()
            guard named else { return false }
            guard let u = o.until else { return true }
            return now < (end(of: u) ?? .distantFuture)   // a date that cannot be read keeps it counting
        }
    }

    static func end(of until: String) -> Date? {
        let f = ISO8601DateFormatter()
        if until.contains("T") {
            let s = until.replacingOccurrences(of: #"\.[0-9]+"#, with: "", options: .regularExpression)
            return f.date(from: s)
        }
        // Foundation reads 2027-02-29 as 1 March: a day that does not exist is not read at all (nil, which fails closed).
        guard let d = f.date(from: until + "T23:59:59Z"), f.string(from: d).hasPrefix(until) else { return nil }
        return d.addingTimeInterval(1)
    }

    // MARK: Freeze and window

    /// The freeze that closes deploys at <now>, if any. Both ends are included: "to" as a date is that whole day, with
    /// HH:MM that whole minute. A freeze with a time zone this phone does not know closes (as an unknown zone on the Mac).
    static func activeFreeze(_ spans: [Freeze], now: Date) -> Freeze? {
        spans.first { f in
            guard let z = zone(f.tz ?? "UTC", local: TimeZone(identifier: "UTC")!) else { return true }
            let p = parts(now, z), at = p.date + " " + p.time
            func stamp(_ s: String, end: Bool) -> String {
                if s.count == 10 { return s + (end ? " 24:00" : " 00:00") }
                return String(s.replacingOccurrences(of: "T", with: " ").prefix(16))
            }
            return stamp(f.from, end: false) <= at && at <= stamp(f.to, end: true)
        }
    }

    /// Whether one of the windows is open at <now> (any one is enough). A window over midnight ("22:00" to "02:00") is
    /// open after its start on its days and before its end on the day after. "tz" missing: this phone's zone.
    static func windowOpen(_ windows: [Window], now: Date, local: TimeZone = .current) -> Bool {
        windows.contains { w in
            guard let z = zone(w.tz, local: local) else { return false }
            let n = parts(now, z), y = parts(now.addingTimeInterval(-86400), z)
            func on(_ day: String, _ date: String) -> Bool {
                (w.days == nil || w.days!.map { String($0.lowercased().prefix(3)) }.contains(day)) && (w.dates == nil || w.dates!.contains(date))
            }
            guard let t = minutes(n.time), let f = minutes(w.from ?? "00:00"), let u = minutes(w.to ?? "24:00") else { return false }
            if f <= u { return on(n.day, n.date) && t >= f && t < u }
            return (on(n.day, n.date) && t >= f) || (on(y.day, y.date) && t < u)
        }
    }

    static func says(_ w: Window) -> String {
        "\((w.days ?? ["every day"]).joined(separator: ", ")) \(w.from ?? "00:00")–\(w.to ?? "24:00")\(w.tz.map { " " + $0 } ?? "")"
    }

    // MARK: Approvals (the two-person rule)

    struct Review: Equatable {
        var login: String
        var state: String          // APPROVED, CHANGES_REQUESTED, COMMENTED, DISMISSED
        var commitID: String?
        var submittedAt: String?
        var url: String?
        /// GitHub's author_association of the review (OWNER, MEMBER, COLLABORATOR, CONTRIBUTOR …), for membersOnly.
        var association: String? = nil
    }

    /// An account GitHub runs for an app ("ci-helper[bot]"): it never approves a deploy, a person does.
    static func isBot(_ login: String) -> Bool { login.lowercased().hasSuffix("[bot]") }

    struct Pull: Equatable {
        var number: Int
        var url: String?
        var head: String?
        var labels: [String] = []
        var reviews: [Review] = []
        /// When the head commit was made (GitHub's commit.committer.date), for dismissStale.
        var headDate: String?
    }

    struct Issue: Equatable {
        var number: Int
        var url: String?
        var title = ""
        var body = ""
        var labels: [String] = []
    }

    struct LabelEvent: Equatable {
        var label: String
        var actor: String
        var createdAt: String?
    }

    struct Approval: Equatable {
        var user: String
        var via: String
        var url: String?
        var at: String?
    }

    static let labelPrefix = "deploy-approved-by:"

    /// Reviews that approve: the newest review of each person who is not <me> (comments do not count), approved, and
    /// of the PR's head when GitHub names both commits (a review of an older head did not see the final content).
    /// dismissStale: only a review that names the head commit counts (as lib/team.sh). A bot never approves; membersOnly:
    /// only a review whose author_association is OWNER or MEMBER counts.
    static func fromReviews(_ pulls: [Pull], me: String, dismissStale: Bool = false, membersOnly: Bool = false) -> [Approval] {
        pulls.flatMap { pr -> [Approval] in
            let byUser = Dictionary(grouping: pr.reviews.filter { !$0.login.isEmpty && $0.login.lowercased() != me.lowercased() && $0.state != "COMMENTED" }) { $0.login }
            return byUser.keys.sorted().compactMap { login in
                // The newest; on a tie the later one in GitHub's order (as jq's max_by).
                let list = byUser[login]!
                var newest = list[0]
                for r in list.dropFirst() where (r.submittedAt ?? "") >= (newest.submittedAt ?? "") { newest = r }
                guard newest.state == "APPROVED", !isBot(login) else { return nil }
                if membersOnly && !["OWNER", "MEMBER"].contains(newest.association ?? "") { return nil }
                if dismissStale {
                    guard let h = pr.head, !h.isEmpty, newest.commitID == h else { return nil }
                } else if let h = pr.head, !h.isEmpty, let c = newest.commitID, c != h { return nil }
                return Approval(user: login, via: "review on PR #\(pr.number)", url: newest.url, at: newest.submittedAt)
            }
        }
    }

    /// Reviews that ask for changes: the newest review of each person who is not <me> asks for changes, on whatever
    /// commit (a dismissed one reads DISMISSED). Counted by `counted` like approvals: only people who may push.
    static func changesRequested(_ pulls: [Pull], me: String) -> [Approval] {
        pulls.flatMap { pr -> [Approval] in
            let byUser = Dictionary(grouping: pr.reviews.filter { !$0.login.isEmpty && $0.login.lowercased() != me.lowercased() && $0.state != "COMMENTED" }) { $0.login }
            return byUser.keys.sorted().compactMap { login in
                let list = byUser[login]!
                var newest = list[0]
                for r in list.dropFirst() where (r.submittedAt ?? "") >= (newest.submittedAt ?? "") { newest = r }
                guard newest.state == "CHANGES_REQUESTED" else { return nil }
                return Approval(user: login, via: "changes requested on PR #\(pr.number)", url: newest.url, at: newest.submittedAt)
            }
        }
    }

    /// Open issues that name the commit by its first 12 characters (7 collide too easily).
    static func naming(_ issues: [Issue], sha: String) -> [Issue] {
        let short = String(sha.prefix(12))
        guard short.count == 12 else { return [] }
        return issues.filter { ($0.title + " " + $0.body).contains(short) }
    }

    /// A label deploy-approved-by:<login> counts only when <login> added it themself (its newest "labeled" event), and
    /// never for <me>. <events> are each item's events by its number. dismissStale: a label on a pull request counts only
    /// when it was added after the head commit and both times are known; a label on an issue naming the commit stays.
    /// A bot never approves. membersOnly: only a login in <members> (the organization's members, as GitHub answered;
    /// nil: not known) counts, so nothing counts while they are not known.
    static func fromLabels(pulls: [Pull], issues: [Issue], events: [Int: [LabelEvent]], me: String, dismissStale: Bool = false,
                           membersOnly: Bool = false, members: Set<String>? = nil) -> [Approval] {
        var seen = Set<Int>(), items: [(Int, String?, [String])] = [], heads: [Int: String?] = [:]
        for p in pulls where seen.insert(p.number).inserted { items.append((p.number, p.url, p.labels)); heads[p.number] = .some(p.headDate) }
        for i in issues where seen.insert(i.number).inserted { items.append((i.number, i.url, i.labels)) }
        func date(_ s: String?) -> Date? {
            s.flatMap { ISO8601DateFormatter().date(from: $0.replacingOccurrences(of: #"\.[0-9]+"#, with: "", options: .regularExpression)) }
        }
        return items.sorted { $0.0 < $1.0 }.flatMap { (num, url, labels) -> [Approval] in
            labels.filter { $0.hasPrefix(labelPrefix) }.compactMap { label in
                let who = String(label.dropFirst(labelPrefix.count))
                guard !who.isEmpty, who.lowercased() != me.lowercased(), !isBot(who) else { return nil }
                if membersOnly && !(members ?? []).contains(where: { $0.lowercased() == who.lowercased() }) { return nil }
                guard let e = events[num]?.last(where: { $0.label == label }), e.actor.lowercased() == who.lowercased() else { return nil }
                if dismissStale, let head = heads[num] {
                    guard let h = date(head), let a = date(e.createdAt), a >= h else { return nil }
                }
                return Approval(user: who, via: "label on #\(num)", url: url, at: e.createdAt)
            }
        }
    }

    /// Only people who may push count; one approval per person (the first found, sorted by login as the CLI does).
    static func counted(_ all: [Approval], canPush: Set<String>) -> [Approval] {
        let allowed = Set(canPush.map { $0.lowercased() })
        var out: [Approval] = [], seen = Set<String>()
        for a in all.filter({ allowed.contains($0.user.lowercased()) }).enumerated().sorted(by: { ($0.element.user.lowercased(), $0.offset) < ($1.element.user.lowercased(), $1.offset) }).map(\.element)
        where seen.insert(a.user.lowercased()).inserted { out.append(a) }
        return out
    }

    /// The groups of approverGroups that one of <have> belongs to (logins in any case), sorted.
    static func groupsCovered(_ have: [Approval], groups: [String: [String]], members: Members = [:]) -> [String] {
        let all = groups.mapValues { list in Set(list.flatMap { name -> [String] in
            let n = name.lowercased()
            return n.hasPrefix("@") ? members[n] ?? [] : [n]
        }) }
        // One person covers one group, also when teams put them in several: those in the fewest groups are placed first.
        let who = Set(have.map { $0.user.lowercased() })
            .map { u in (user: u, groups: all.filter { $0.value.contains(u) }.keys.sorted()) }
            .sorted { ($0.groups.count, $0.user) < ($1.groups.count, $1.user) }
        var covered = Set<String>()
        for person in who {
            if let free = person.groups.first(where: { !covered.contains($0) }) { covered.insert(free) }
        }
        return covered.sorted()
    }

    /// With approvalsValidHours, approvals older than that no longer count, and one whose time is not known (nil hours) neither.
    static func expire(_ have: [Approval], validHours: Int?, now: Date) -> (have: [Approval], expired: [(Approval, Int?)]) {
        guard let h = validHours else { return (have, []) }
        let f = ISO8601DateFormatter()
        var keep: [Approval] = [], gone: [(Approval, Int?)] = []
        for a in have {
            let at = a.at.flatMap { f.date(from: $0.replacingOccurrences(of: #"\.[0-9]+"#, with: "", options: .regularExpression)) }
            guard let age = at.map({ now.timeIntervalSince($0) }) else { gone.append((a, nil)); continue }
            if age > Double(h) * 3600 { gone.append((a, Int(age / 3600))) } else { keep.append(a) }
        }
        return (keep, gone)
    }

    static func ageText(_ hours: Int?) -> String { hours.map { "\($0) h" } ?? L("time not known", "Zeit unbekannt") }

    // MARK: The decision

    enum Action: Equatable { case deploy(production: Bool), rollback, cancel }

    /// What GitHub said about the approvals of the commit to deploy.
    enum ApprovalAnswer: Equatable {
        case found([Approval])
        /// GitHub could not be read (offline, rate limit, no token): not "no approvals".
        case unreadable(String)
    }

    struct Decision: Equatable {
        var allowed: Bool
        /// Stable codes for the audit log and support: observer, file, phone, phone.hours, phone.rollback, freeze, window, approvals.unreadable,
        /// approvals.blocked, approvals.missing, approvals.groups, login.unknown.
        var codes: [String]
        var reasons: [String]
        var need = 0
        var have: [Approval] = []
        var expired: [String] = []
        /// approvalsFromGroups: the groups that approved it.
        var groups: [String] = []
    }

    /// Whether <action> on <project> may go ahead under <rules>. <login> is the GitHub login of this phone's token (nil:
    /// not known). Order as on the Mac: observer, then (production deploys only) the file's problems, the "iphone" rules
    /// (which only this app reads), freeze, window and approvals. A rollback and a cancel are refused only for observers: they are how a bad deploy is undone.
    static func decide(_ action: Action, project: String, rules: Rules, login: String?, approvals: ApprovalAnswer?, now: Date,
                       local: TimeZone = .current, changesRequested: [Approval] = [], members: Members = [:]) -> Decision {
        var d = Decision(allowed: true, codes: [], reasons: [])
        func refuse(_ code: String, _ why: String) { d.allowed = false; d.codes.append(code); d.reasons.append(why) }
        if let login, isObserver(login, rules.observers, now: now, members: members) {
            refuse("observer", L("\(login) is an observer in deploy-center.json: observers can look, not deploy.",
                                 "\(login) ist Beobachter in deploy-center.json: Beobachter können schauen, nicht deployen."))
            return d
        }
        if login == nil, !rules.observers.isEmpty {
            refuse("login.unknown", L("deploy-center.json lists observers, and this phone does not know its GitHub login: add a GitHub token.",
                                      "deploy-center.json nennt Beobachter, und dieses iPhone kennt seinen GitHub-Login nicht: GitHub-Token hinzufügen."))
            return d
        }
        if case .rollback = action, !rules.phoneRollback {
            refuse("phone.rollback", L("deploy-center.json does not allow rollbacks of \(project) from the iPhone app (\"iphone\": allowRollback false). Roll back from a Mac.",
                                       "deploy-center.json erlaubt keine Rollbacks von \(project) aus der iPhone-App (\"iphone\": allowRollback false). Vom Mac zurückrollen."))
            return d
        }
        guard case .deploy(production: true) = action else { return d }
        if !rules.problems.isEmpty {
            refuse("file", L("deploy-center.json has errors (\(rules.problems.prefix(3).joined(separator: "; "))). Until it is fixed, \(project) is not deployed from here.",
                             "deploy-center.json hat Fehler (\(rules.problems.prefix(3).joined(separator: "; "))). Bis das behoben ist, wird \(project) nicht von hier deployt."))
            return d
        }
        if !rules.phoneDeploy {
            refuse("phone", L("deploy-center.json does not allow production deploys of \(project) from the iPhone app (\"iphone\": allowDeploy false). Deploy from a Mac.",
                              "deploy-center.json erlaubt keine Produktions-Deploys von \(project) aus der iPhone-App (\"iphone\": allowDeploy false). Vom Mac deployen."))
            return d
        }
        if let h = rules.phoneHours, !h.isEmpty, !windowOpen(h, now: now, local: local) {
            let says = h.map(says).joined(separator: "; ")
            refuse("phone.hours", L("Production deploys from the iPhone app only \(says) (deploy-center.json).",
                                    "Produktions-Deploys aus der iPhone-App nur \(says) (deploy-center.json)."))
            return d
        }
        if let f = activeFreeze(rules.freeze, now: now) {
            let why = f.reason.map { " „\($0.prefix(80))“" } ?? ""
            refuse("freeze", L("Deploys are frozen\(why) until \(f.to)\(f.tz.map { " " + $0 } ?? "").",
                               "Deploys sind eingefroren\(why) bis \(f.to)\(f.tz.map { " " + $0 } ?? "")."))
            return d
        }
        if let w = rules.window, !w.isEmpty, !windowOpen(w, now: now, local: local) {
            let says = w.map(says).joined(separator: "; ")
            refuse("window", L("Outside the shared deploy window (\(says)).", "Außerhalb des gemeinsamen Deploy-Fensters (\(says))."))
            return d
        }
        // approvalsFromGroups: each group needs one approval, so it needs at least that many.
        let need = max(approvalsNeeded(rules, now: now, onPhone: true), rules.approvalsFromGroups)
        d.need = need
        guard need > 0 else { return d }
        switch approvals {
        case nil:
            refuse("approvals.unreadable", L("\(project) needs \(need) approval(s); they have not been checked yet.",
                                             "\(project) braucht \(need) Freigabe(n); sie sind noch nicht geprüft."))
        case .unreadable(let why):
            refuse("approvals.unreadable", L("\(project) needs \(need) approval(s), but GitHub could not be read to check them (\(why)). Nothing was started.",
                                             "\(project) braucht \(need) Freigabe(n), aber GitHub war nicht lesbar (\(why)). Es wurde nichts gestartet."))
        case .found(let all):
            let e = expire(all, validHours: rules.approvalsValidHours, now: now)
            d.have = e.have
            if rules.blockOnChangesRequested, !changesRequested.isEmpty {
                let who = changesRequested.map { "\($0.user) (\($0.via))" }.joined(separator: ", ")
                refuse("approvals.blocked", L("Changes were requested on \(project) by \(who); it does not go live until that is resolved.",
                                              "Für \(project) wurden Änderungen angefordert von \(who); es geht nicht live, bis das geklärt ist."))
                return d
            }
            d.expired = e.expired.map { "\($0.0.user) (\($0.0.via), \(ageText($0.1)))" }
            if rules.approvalsFromGroups > 0 { d.groups = groupsCovered(e.have, groups: rules.approverGroups, members: members) }
            if e.have.count < need {
                var why = L("\(project) needs \(need) approval(s) from someone other than you; found \(e.have.count).",
                            "\(project) braucht \(need) Freigabe(n) von jemand anderem als dir; gefunden: \(e.have.count).")
                if !d.expired.isEmpty, let h = rules.approvalsValidHours {
                    why += " " + L("Expired (approvals count for \(h) h): \(d.expired.joined(separator: ", ")). Ask again.",
                                   "Abgelaufen (Freigaben gelten \(h) h): \(d.expired.joined(separator: ", ")). Neu anfragen.")
                }
                refuse("approvals.missing", why)
            } else if d.groups.count < rules.approvalsFromGroups {
                let open = rules.approverGroups.keys.sorted().filter { !d.groups.contains($0) }.joined(separator: ", ")
                refuse("approvals.groups", L("\(project) needs approvals from \(rules.approvalsFromGroups) different groups; found \(d.groups.count). Still open: \(open).",
                                             "\(project) braucht Freigaben aus \(rules.approvalsFromGroups) verschiedenen Gruppen; gefunden: \(d.groups.count). Noch offen: \(open)."))
            }
        }
        return d
    }
}
