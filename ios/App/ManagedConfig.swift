// Deploy Center for iPhone — Managed app configuration: what a company's device management (MDM: Intune, Jamf, Kandji …)
// sets for the app in UserDefaults under "com.apple.configuration.managed". Pure logic: the dictionary in, typed values
// and their problems out, so ios/Tests can check it. ios/Config/managed-app-config.xml describes the same keys for the
// MDM console; ios/Tests/check-managed-config.py holds the two together.
//
// Rules: a managed value only tightens (it can turn the lock on, not off; shorten the grace time, not lengthen it). A value of
// the wrong type is ignored and named in `problems` (the IT sees a typo instead of a silently looser phone). Keys are never
// taken from here: a secret in AppConfig is readable by every MDM admin, so there is no key for one.

import Foundation

struct ManagedConfig: Equatable {
    static let defaultsKey = "com.apple.configuration.managed"
    static let feedbackKey = "com.apple.feedback.managed"

    enum Role: String, CaseIterable { case viewer, deployer, admin }

    var organizationName: String?
    var supportURL: URL?
    var role: Role?
    var requireAppLock: Bool?
    var maxLockGraceMinutes: Int?
    var biometricsOnly: Bool?
    var strictKeyProtection: Bool?
    var typeToConfirm: Bool?
    var allowDeployFromPhone: Bool?
    var allowRollbackFromPhone: Bool?
    var allowSettingsExport: Bool?
    var allowDiagnosticsShare: Bool?
    var hideProjectNames: Bool?
    var allowSpotlight: Bool?
    var allowMacLink: Bool?
    var allowMacRemote: Bool?
    var allowDemoMode: Bool?
    var allowedProviders: [String]?
    var vercelTeamIds: [String]?
    /// The name of the company's account ("Client North"), shown where the key is typed; never a key.
    var accountLabel: String?
    var githubOrgs: [String]?
    var blockedProjects: [String]?
    var keyMaxAgeDays: Int?
    var maxBulkDeploy: Int?
    var undoWindowMinSeconds: Int?
    var minimumAppVersion: String?
    var notificationPreview: String?
    /// Keys (IDEEN-74 G): only fine-grained GitHub tokens, keys from the Mac link allowed, the company's own OAuth app
    /// for the GitHub sign-in, and whether the person may change a key after set-up (deleting stays possible).
    var githubFineGrainedOnly: Bool?
    var allowLinkedKeys: Bool?
    var githubOAuthClientId: String?
    var allowKeyEdit: Bool?
    /// Hosts the links of deploy-center.json (runbook, monitoring, incident, contact) may point to; nil: any https host.
    var allowedLinkHosts: [String]?
    /// Where ticket keys (OPS-123) and change numbers (CHG0012345) of commits link to: the id is appended (IDEEN-74 P 1084).
    var ticketBaseUrl: String?
    var changeBaseUrl: String?
    var ticketBase: URL? { TicketLinks.base(ticketBaseUrl) }
    var changeBase: URL? { TicketLinks.base(changeBaseUrl) }
    /// Only accounts whose e-mail address is in one of these domains (IDEEN-74 H 583): a private account is refused.
    var allowedEmailDomains: [String]?
    /// false: build costs, budgets and savings are not shown on this device (IDEEN-74 M 959).
    var showCosts: Bool?
    /// Addresses the shared deploy report is addressed to (IDEEN-74 N 1026): the mail draft fills them in; at most 20.
    var reportRecipients: [String]?
    var allowShareSheet: Bool?
    var allowWidgetsDetails: Bool?
    var allowLiveActivities: Bool?
    var allowQRLink: Bool?
    var renderOwnerIds: [String]?
    /// "owner/name": the one repo whose deploy-center.json holds the team rules for every project.
    var teamFileRepo: String?
    var auditRetentionDays: Int?
    var auditLogLocked: Bool?
    var supportEmail: String?
    /// "mon-fri 08:00-18:00": production deploys from the phone only then (in timeZone).
    var workHours: TeamRules.Window?
    var timeZone: String?
    var jailbreakPolicy: String?
    /// "small", "agency" or "regulated": the profile the page Policy in force measures the team file against.
    var complianceProfile: String?
    var minimumOSVersion: String?
    var screenshotProtection: Bool?
    var managedPasteboard: Bool?
    var feedbackDisabled: Bool?
    /// "preview", "production": what the phone may deploy to.
    var allowedDeployTargets: [String]?
    var readOnlyProjects: [String]?
    var requireApprovals: Int?
    /// Fixed freezes: "2026-12-20/2027-01-02" (whole days) or "2026-12-20T18:00/2027-01-02T08:00", in timeZone (UTC without).
    var freezeCalendar: [TeamRules.Freeze]?
    /// Network and privacy (IDEEN-74 I674, I701, J724, J759): days the history cache is kept, the timeout of one call for
    /// slow company proxies, the shortest automatic refresh in the foreground, and IP addresses masked in shared logs.
    var retentionDays: Int?
    var requestTimeoutSeconds: Int?
    var minRefreshMinutes: Int?
    var maskIPs: Bool?
    /// Keys that were set but could not be used, with why (for the settings page and the MDM feedback).
    var problems: [String] = []
    /// Keys this version does not know (a newer profile, or a typo).
    var unknown: [String] = []

    /// Every key the app reads, with its type, as ios/Config/managed-app-config.xml must list them.
    static let keys: [(name: String, type: String)] = [
        ("organizationName", "string"), ("supportURL", "string"), ("role", "string"),
        ("requireAppLock", "boolean"), ("maxLockGraceMinutes", "integer"), ("biometricsOnly", "boolean"),
        ("strictKeyProtection", "boolean"), ("typeToConfirm", "boolean"),("allowDeployFromPhone", "boolean"), ("allowRollbackFromPhone", "boolean"),
        ("allowSettingsExport", "boolean"), ("allowDiagnosticsShare", "boolean"), ("hideProjectNames", "boolean"),
        ("allowSpotlight", "boolean"), ("allowMacLink", "boolean"), ("allowMacRemote", "boolean"), ("allowDemoMode", "boolean"),
        ("allowedProviders", "string[]"), ("vercelTeamIds", "string[]"), ("accountLabel", "string"), ("githubOrgs", "string[]"), ("blockedProjects", "string[]"),
        ("keyMaxAgeDays", "integer"), ("maxBulkDeploy", "integer"), ("undoWindowMinSeconds", "integer"),
        ("minimumAppVersion", "string"), ("notificationPreview", "string"),
        ("githubFineGrainedOnly", "boolean"), ("allowLinkedKeys", "boolean"), ("githubOAuthClientId", "string"), ("allowKeyEdit", "boolean"),
        ("allowedLinkHosts", "string[]"), ("ticketBaseUrl", "string"), ("changeBaseUrl", "string"),
        ("allowedEmailDomains", "string[]"),
        ("allowShareSheet", "boolean"), ("allowWidgetsDetails", "boolean"), ("allowLiveActivities", "boolean"), ("allowQRLink", "boolean"),
        ("renderOwnerIds", "string[]"), ("teamFileRepo", "string"), ("auditRetentionDays", "integer"), ("auditLogLocked", "boolean"),
        ("supportEmail", "string"), ("workHours", "string"), ("timeZone", "string"),
        ("jailbreakPolicy", "string"), ("minimumOSVersion", "string"), ("screenshotProtection", "boolean"), ("managedPasteboard", "boolean"),
        ("feedbackDisabled", "boolean"), ("allowedDeployTargets", "string[]"), ("readOnlyProjects", "string[]"), ("requireApprovals", "integer"),
        ("freezeCalendar", "string[]"), ("showCosts", "boolean"),
        ("retentionDays", "integer"), ("requestTimeoutSeconds", "integer"), ("minRefreshMinutes", "integer"), ("maskIPs", "boolean"),
        ("reportRecipients", "string[]"), ("complianceProfile", "string"),
    ]
    static let providers = ["vercel", "render", "github"]
    static let previews = ["none", "counts", "full"]
    static let targets = ["preview", "production"]
    static let jailbreakPolicies = ["warn", "block"]
    static let complianceProfiles = ["small", "agency", "regulated"]

    var isManaged: Bool { self != ManagedConfig() }
    /// What the MDM set for this app now (an empty configuration when none).
    static var current: ManagedConfig { read(UserDefaults.standard.dictionary(forKey: defaultsKey)) }

    // MARK: Reading

    /// Writes the feedback for the MDM (only when managed: an unmanaged phone has nobody to report to).
    static func report(_ feedback: [String: Any], config: ManagedConfig, to defaults: UserDefaults = .standard) {
        guard config.isManaged else { return }
        defaults.set(feedback, forKey: feedbackKey)
    }

    static func read(_ d: [String: Any]?) -> ManagedConfig {
        var c = ManagedConfig()
        guard let d else { return c }
        let known = Set(keys.map(\.name))
        c.unknown = d.keys.filter { !known.contains($0) }.sorted()
        func bool(_ k: String) -> Bool? {
            guard let v = d[k] else { return nil }
            if let n = v as? NSNumber, String(cString: n.objCType) == "c" { return n.boolValue }
            if let b = v as? Bool { return b }
            c.problems.append("\(k): must be true or false"); return nil
        }
        func int(_ k: String, _ r: ClosedRange<Int>) -> Int? {
            guard let v = d[k] else { return nil }
            if let n = v as? NSNumber, String(cString: n.objCType) != "c", n.doubleValue == n.doubleValue.rounded(), r.contains(n.intValue) { return n.intValue }
            c.problems.append("\(k): must be a whole number from \(r.lowerBound) to \(r.upperBound)"); return nil
        }
        func text(_ k: String, max: Int = 200) -> String? {
            guard let v = d[k] else { return nil }
            if let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= max,
               s.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) { return s }
            c.problems.append("\(k): must be a text of 1 to \(max) characters"); return nil
        }
        func list(_ k: String, allowed: [String]? = nil) -> [String]? {
            guard let v = d[k] else { return nil }
            let items: [String]?
            if let a = v as? [Any] { let s = a.compactMap { $0 as? String }; items = s.count == a.count ? s : nil }
            else if let s = v as? String { items = s.split(separator: ",").map { String($0) } }   // one comma-separated string (some consoles have no lists)
            else { items = nil }
            guard let raw = items else { c.problems.append("\(k): must be a list of texts"); return nil }
            let clean = raw.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard clean.count <= 200, clean.allSatisfy({ $0.count <= 200 }) else { c.problems.append("\(k): at most 200 entries of 200 characters"); return nil }
            if let allowed {
                let bad = clean.filter { !allowed.contains($0.lowercased()) }
                if !bad.isEmpty { c.problems.append("\(k): \(bad.joined(separator: ", ")) is not one of \(allowed.joined(separator: ", "))"); return nil }
                return clean.map { $0.lowercased() }
            }
            return clean
        }
        c.organizationName = text("organizationName", max: 80)
        if let s = text("supportURL", max: 500) {
            if let u = URL(string: s), u.scheme == "https" || u.scheme == "mailto", u.host != nil || u.scheme == "mailto", u.user == nil { c.supportURL = u }
            else { c.problems.append("supportURL: must be an https:// or mailto: address") }
        }
        if let s = text("role", max: 20) { if let r = Role(rawValue: s.lowercased()) { c.role = r } else { c.problems.append("role: must be viewer, deployer or admin") } }
        c.requireAppLock = bool("requireAppLock")
        c.maxLockGraceMinutes = int("maxLockGraceMinutes", 0...60)
        c.biometricsOnly = bool("biometricsOnly")
        c.strictKeyProtection = bool("strictKeyProtection")
        c.typeToConfirm = bool("typeToConfirm")
        c.allowDeployFromPhone = bool("allowDeployFromPhone")
        c.allowRollbackFromPhone = bool("allowRollbackFromPhone")
        c.allowSettingsExport = bool("allowSettingsExport")
        c.allowDiagnosticsShare = bool("allowDiagnosticsShare")
        c.hideProjectNames = bool("hideProjectNames")
        c.allowSpotlight = bool("allowSpotlight")
        c.allowMacLink = bool("allowMacLink")
        c.allowMacRemote = bool("allowMacRemote")
        c.allowDemoMode = bool("allowDemoMode")
        c.allowedProviders = list("allowedProviders", allowed: providers)
        c.vercelTeamIds = list("vercelTeamIds")
        c.accountLabel = text("accountLabel", max: 40)
        c.githubOrgs = list("githubOrgs").map { $0.map { $0.lowercased() } }
        c.blockedProjects = list("blockedProjects")
        c.keyMaxAgeDays = int("keyMaxAgeDays", 1...3650)
        c.maxBulkDeploy = int("maxBulkDeploy", 1...500)
        c.undoWindowMinSeconds = int("undoWindowMinSeconds", 0...30)
        c.retentionDays = int("retentionDays", 1...365)
        c.requestTimeoutSeconds = int("requestTimeoutSeconds", 10...120)
        c.minRefreshMinutes = int("minRefreshMinutes", 1...1440)
        c.maskIPs = bool("maskIPs")
        if let v = text("minimumAppVersion", max: 20) {
            if version(v) != nil { c.minimumAppVersion = v } else { c.problems.append("minimumAppVersion: must look like 1.2, 1.2.3 or 1.2.3 (45)") }
        }
        if let p = text("notificationPreview", max: 10) {
            if previews.contains(p.lowercased()) { c.notificationPreview = p.lowercased() } else { c.problems.append("notificationPreview: must be none, counts or full") }
        }
        c.githubFineGrainedOnly = bool("githubFineGrainedOnly")
        c.allowLinkedKeys = bool("allowLinkedKeys")
        if let id = text("githubOAuthClientId", max: 40) {
            if DeviceFlow.validClientId(id) { c.githubOAuthClientId = id } else { c.problems.append("githubOAuthClientId: letters, digits and dots only") }
        }
        c.allowKeyEdit = bool("allowKeyEdit")
        if let hosts = list("allowedLinkHosts") {
            let bad = hosts.filter { !TeamLinks.isHostPattern($0) }
            if bad.isEmpty { c.allowedLinkHosts = hosts.map { $0.lowercased() } }
            else { c.problems.append("allowedLinkHosts: \(bad.joined(separator: ", ")) is not a host name (example.com or *.example.com)") }
        }
        for k in ["ticketBaseUrl", "changeBaseUrl"] {
            guard let u = text(k, max: 300) else { continue }
            if TicketLinks.base(u) == nil { c.problems.append("\(k): must be an https:// address without a user or password") }
            else if k == "ticketBaseUrl" { c.ticketBaseUrl = u } else { c.changeBaseUrl = u }
        }
        if let l = list("allowedEmailDomains") {
            let bad = l.filter { AccountIdentity.domain(ofEmail: "x@" + $0) == nil }
            if bad.isEmpty { c.allowedEmailDomains = l.map { $0.lowercased() } } else { c.problems.append("allowedEmailDomains: \(bad.joined(separator: ", ")) is not a domain") }
        }
        c.allowShareSheet = bool("allowShareSheet")
        c.allowWidgetsDetails = bool("allowWidgetsDetails")
        c.allowLiveActivities = bool("allowLiveActivities")
        c.allowQRLink = bool("allowQRLink")
        c.renderOwnerIds = list("renderOwnerIds")
        if let r = text("teamFileRepo", max: 140) {
            if r.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil { c.teamFileRepo = r }
            else { c.problems.append("teamFileRepo: must be owner/name") }
        }
        c.auditRetentionDays = int("auditRetentionDays", 1...3650)
        c.auditLogLocked = bool("auditLogLocked")
        if let m = text("supportEmail", max: 200) {
            if m.range(of: #"^[^@\s/:]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil { c.supportEmail = m }
            else { c.problems.append("supportEmail: must be an e-mail address") }
        }
        if let z = text("timeZone", max: 60) {
            if TimeZone(identifier: z) != nil { c.timeZone = z } else { c.problems.append("timeZone: \(z) is not a known time zone (like Europe/Berlin)") }
        }
        if let w = text("workHours", max: 60) {
            if var win = Self.workHours(w) { win.tz = c.timeZone; c.workHours = win }
            else { c.problems.append("workHours: must look like mon-fri 08:00-18:00") }
        }
        if let j = text("jailbreakPolicy", max: 10) {
            if jailbreakPolicies.contains(j.lowercased()) { c.jailbreakPolicy = j.lowercased() } else { c.problems.append("jailbreakPolicy: must be warn or block") }
        }
        if let v = text("complianceProfile", max: 20) {
            if complianceProfiles.contains(v.lowercased()) { c.complianceProfile = v.lowercased() }
            else { c.problems.append("complianceProfile: must be small, agency or regulated") }
        }
        if let v = text("minimumOSVersion", max: 20) {
            if osVersion(v) != nil { c.minimumOSVersion = v } else { c.problems.append("minimumOSVersion: must look like 17, 17.4 or 17.4.1") }
        }
        c.screenshotProtection = bool("screenshotProtection")
        c.managedPasteboard = bool("managedPasteboard")
        c.feedbackDisabled = bool("feedbackDisabled")
        c.allowedDeployTargets = list("allowedDeployTargets", allowed: targets)
        c.readOnlyProjects = list("readOnlyProjects")
        c.requireApprovals = int("requireApprovals", 0...5)
        if let raw = list("freezeCalendar") {
            var spans: [TeamRules.Freeze] = []
            for f in raw {
                let p = f.split(separator: "/", omittingEmptySubsequences: false).map { String($0) }
                if p.count == 2, TeamRules.isStamp(p[0]), TeamRules.isStamp(p[1]), p[0].count == p[1].count, p[0] <= p[1] {
                    spans.append(TeamRules.Freeze(from: p[0], to: p[1], reason: nil, tz: c.timeZone ?? "UTC"))
                } else { c.problems.append("freezeCalendar: \(f) must look like 2026-12-20/2027-01-02 or 2026-12-20T18:00/2027-01-02T08:00") }
            }
            c.freezeCalendar = spans
        }
        c.showCosts = bool("showCosts")
        if let l = list("reportRecipients") {
            let bad = l.filter { AccountIdentity.domain(ofEmail: $0) == nil }
            if !bad.isEmpty { c.problems.append("reportRecipients: \(bad.joined(separator: ", ")) is not an e-mail address") }
            else if l.count > 20 { c.problems.append("reportRecipients: at most 20 addresses") }
            else { c.reportRecipients = l.map { $0.lowercased() } }
        }
        c.problems.sort()
        return c
    }

    /// "mon-fri 08:00-18:00", "mon,wed,fri 09:00-17:00", "08:00-18:00" (every day), "sat-sun 22:00-02:00" (over midnight).
    static func workHours(_ s: String) -> TeamRules.Window? {
        let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
        let parts = s.lowercased().split(separator: " ").map { String($0) }
        guard (1...2).contains(parts.count) else { return nil }
        let span = parts.last!.split(separator: "-").map { String($0) }
        guard span.count == 2, TeamRules.minutes(span[0]) != nil, TeamRules.minutes(span[1]) != nil, span[0].count == 5, span[1].count == 5 else { return nil }
        var on: [String]? = nil
        if parts.count == 2 {
            var picked: [String] = []
            for item in parts[0].split(separator: ",") {
                let r = item.split(separator: "-").map { String($0) }
                guard let a = r.first.flatMap({ days.firstIndex(of: $0) }), r.count <= 2 else { return nil }
                guard let b = r.count == 2 ? days.firstIndex(of: r[1]) : a else { return nil }
                var i = a
                while true { picked.append(days[i]); if i == b { break }; i = (i + 1) % 7 }   // "fri-mon" wraps over the weekend
            }
            on = days.filter { picked.contains($0) }
        }
        return TeamRules.Window(days: on, from: span[0], to: span[1], tz: nil, dates: nil)
    }

    /// "17", "17.4", "17.4.1" as three numbers (iOS versions have one to three parts).
    static func osVersion(_ s: String) -> [Int]? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(p.count) else { return nil }
        let n = p.compactMap { Int($0) }
        guard n.count == p.count, n.allSatisfy({ $0 >= 0 }) else { return nil }
        return n + Array(repeating: 0, count: 3 - n.count)
    }

    /// Whether <current> (like "17.4.1") is at least <minimumOSVersion>; "17.4.1" is below "17.5", "17.5" is "17.5.0".
    func osOK(_ current: String) -> Bool {
        guard let m = minimumOSVersion.flatMap(Self.osVersion) else { return true }
        guard let c = Self.osVersion(current) else { return false }
        return c.lexicographicallyPrecedes(m) == false
    }

    // MARK: The effective values (managed only tightens)

    /// The lock on open: on when the person or the MDM turns it on.
    func appLock(user: Bool) -> Bool { user || requireAppLock == true }
    /// The grace time before the lock comes back: the shorter of the person's and the MDM's.
    func lockGrace(user: Int) -> Int { min(user, maxLockGraceMinutes ?? user) }
    func biometrics(user: Bool) -> Bool { user || biometricsOnly == true }
    func strictKeys(user: Bool) -> Bool { user || strictKeyProtection == true }
    /// Typing the project name, or the number of projects, before a deploy.
    func typesToConfirm(user: Bool) -> Bool { user || typeToConfirm == true }
    func hideNames(user: Bool) -> Bool { user || hideProjectNames == true }
    /// Costs are shown when the person wants them and the MDM does not hide them.
    func costs(user: Bool) -> Bool { user && showCosts != false }
    func spotlight(user: Bool) -> Bool { user && allowSpotlight != false }
    func undoSeconds(user: Int) -> Int { max(user, undoWindowMinSeconds ?? 0) }
    /// The notification preview: the stricter of the person's choice and the MDM's.
    func preview(user: String) -> String {
        let order = ["none": 0, "counts": 1, "full": 2]
        guard let m = notificationPreview else { return user }
        return (order[m] ?? 2) < (order[user] ?? 2) ? m : user
    }

    func shareSheet(user: Bool) -> Bool { user && allowShareSheet != false }
    func widgetDetails(user: Bool) -> Bool { user && allowWidgetsDetails != false }
    func liveActivities(user: Bool) -> Bool { user && allowLiveActivities != false }
    func screenshotGuard(user: Bool) -> Bool { user || screenshotProtection == true }
    /// Approvals needed for a production deploy: the larger of deploy-center.json's and the MDM's.
    func approvals(team: Int) -> Int { max(team, requireApprovals ?? 0) }
    /// Days the audit log keeps entries: the person's choice, but never shorter than the MDM's.
    func auditDays(user: Int) -> Int { max(user, auditRetentionDays ?? 0) }
    /// Where help goes: the IT's address when set (supportURL, else supportEmail), else nil (the project's issues).
    var supportLink: URL? { supportURL ?? supportEmail.flatMap { URL(string: "mailto:" + $0) } }

    /// Where a value comes from, for the settings ("Set by your organization").
    enum Source: String, Equatable { case managed, user, standard }
    struct Effective<T: Equatable>: Equatable { var value: T; var source: Source; var locked: Bool { source == .managed } }

    /// The effective value with its source: the MDM's when it holds the person back (it is as strict as or stricter than
    /// their choice, and not the loosest value anyway), else the person's, else the standard. <tighter>(a, b): a is stricter.
    /// The MDM never loosens: a managed value looser than the person's choice leaves their choice.
    static func effective<T: Equatable>(managed: T?, user: T?, standard: T, loosest: T, tighter: (T, T) -> Bool) -> Effective<T> {
        let mine = user ?? standard
        if let m = managed, m != loosest, m == mine || tighter(m, mine) { return Effective(value: m, source: .managed) }
        return Effective(value: mine, source: user == nil ? .standard : .user)
    }
    /// For a switch where on is the stricter value (the app lock, Face ID only, hidden names).
    static func effective(managedOn m: Bool?, user: Bool?, standard: Bool) -> Effective<Bool> {
        effective(managed: m, user: user, standard: standard, loosest: false) { a, b in a && !b }
    }
    /// For a switch where off is the stricter value (Spotlight, widget details, the share sheet).
    static func effective(managedOff m: Bool?, user: Bool?, standard: Bool) -> Effective<Bool> {
        effective(managed: m, user: user, standard: standard, loosest: true) { a, b in !a && b }
    }

    /// Whether this version is at least <minimumAppVersion> (nil: no minimum).
    /// <build>: CFBundleVersion, compared only when the minimum names one ("1.4.0 (120)", IDEEN-74 Q 1114).
    func versionOK(_ current: String, build: String? = nil) -> Bool {
        guard let m = minimumAppVersion.flatMap(Self.version) else { return true }
        guard var c = Self.version(current), c.count == 3 else { return false }
        if m.count == 4 { c.append(build.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0) }
        return c.lexicographicallyPrecedes(m) == false
    }

    /// "1.2" or "1.2.3" as three numbers; "1.2.3 (45)" adds the build as a fourth.
    static func version(_ s: String) -> [Int]? {
        if let open = s.range(of: " ("), s.hasSuffix(")") {
            let b = s[open.upperBound..<s.index(before: s.endIndex)]
            guard !b.isEmpty, b.allSatisfy(\.isNumber), b.count <= 9, let n = Int(b), let v = version(String(s[..<open.lowerBound])) else { return nil }
            return v + [n]
        }
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(p.count) else { return nil }
        let n = p.compactMap { Int($0) }
        guard n.count == p.count, n.allSatisfy({ $0 >= 0 }) else { return nil }
        return n + Array(repeating: 0, count: 3 - n.count)
    }

    /// A project name matched against blockedProjects: the exact name (any case), or a prefix ending in "*".
    func blocked(_ project: String) -> Bool { Self.matches(project, blockedProjects ?? []) }

    /// A name against patterns as the roles in deploy-center.json read them: exact (any case), "shop-*" (prefix),
    /// "*-prod" (suffix), "*" (all).
    static func matches(_ name: String, _ patterns: [String]) -> Bool {
        let n = name.lowercased()
        return patterns.contains { raw in
            let p = raw.lowercased()
            if p == "*" { return true }
            if p.hasSuffix("*") { return n.hasPrefix(p.dropLast()) }
            if p.hasPrefix("*") { return n.hasSuffix(p.dropFirst()) }
            return n == p
        }
    }

    func providerAllowed(_ provider: String) -> Bool { allowedProviders.map { $0.contains(provider.lowercased()) } ?? true }
    func teamAllowed(_ vercelTeam: String) -> Bool { vercelTeamIds.map { $0.contains(vercelTeam) } ?? true }
    /// renderOwnerIds left empty: all workspaces (docs/MDM.md).
    func ownerAllowed(_ renderOwner: String) -> Bool { renderOwnerIds.map { $0.isEmpty || $0.contains(renderOwner) } ?? true }
    /// With exactly one allowed team there is nothing to choose: the app reads it, so the person types only the key.
    var presetVercelTeam: String? { vercelTeamIds?.count == 1 ? vercelTeamIds?.first : nil }

    /// The line where the keys are typed, when the company named the account or set its one team; else nil.
    var companyAccountNote: String? {
        let org = organizationName ?? L("your organization", "deine Organisation")
        switch (accountLabel, presetVercelTeam) {
        case let (label?, team?): return L("Company account „\(label)“, Vercel team \(team), set by \(org): type only the key.",
                                           "Firmenkonto „\(label)“, Vercel-Team \(team), von \(org) festgelegt: nur den Schlüssel eintippen.")
        case let (nil, team?): return L("Vercel team \(team) is set by \(org): type only the key.", "Das Vercel-Team \(team) ist von \(org) festgelegt: nur den Schlüssel eintippen.")
        case let (label?, nil): return L("Company account „\(label)“, set by \(org).", "Firmenkonto „\(label)“, von \(org) festgelegt.")
        default: return nil
        }
    }

    /// The team a Vercel token reads; nil is the personal account, which vercelTeamIds leaves out.
    func vercelTeamReadable(_ team: String?) -> Bool { vercelTeamIds == nil || team.map(teamAllowed) == true }
    /// A project in readOnlyProjects: looked at, never deployed or rolled back from the phone.
    func readOnly(_ project: String) -> Bool { Self.matches(project, readOnlyProjects ?? []) }
    func targetAllowed(_ target: String) -> Bool { allowedDeployTargets.map { $0.contains(target.lowercased()) } ?? true }
    /// "acme/shop" against githubOrgs (any case).
    func repoAllowed(_ repo: String) -> Bool {
        guard let orgs = githubOrgs else { return true }
        return orgs.contains(String(repo.split(separator: "/").first ?? "").lowercased())
    }

    enum Action: Equatable {
        case deploy, rollback, bulkDeploy(Int), exportSettings, shareDiagnostics, demoMode, linkMac, macRemote, linkQR, share, feedback
        /// Saving or replacing a key, using keys that came with the Mac link. Deleting a key is never refused (an emergency).
        case saveKey, linkedKeys, deleteKey
        /// Starts, stops or switches something on a host.
        var changesAHost: Bool { switch self { case .deploy, .rollback, .bulkDeploy: return true; default: return false } }
    }

    /// Why the MDM does not allow <action> (on <project>), or nil when it does. Rollback is a deploy's way back: allowed
    /// unless turned off on its own, even when deploys from the phone are off. With <now>, a production deploy also keeps
    /// to workHours and the freezes (<freezes>: Freeze.timeline of all sources; a break glass passes a freeze, not the rest).
    func refusal(_ action: Action, project: String? = nil, target: String = "production", now: Date? = nil,
                 freezes: (spans: [Freeze.Span], unreadable: Int)? = nil, breakGlassReason: String? = nil, zone: TimeZone = .current) -> String? {
        let org = organizationName ?? L("your organization", "deine Organisation")
        if role == .viewer, action.changesAHost {
            return L("\(org) set this iPhone to look only.", "\(org) hat dieses iPhone auf „nur ansehen“ gestellt.")
        }
        switch action {
        case .deploy, .bulkDeploy:
            if allowDeployFromPhone == false { return L("\(org) does not allow deploys from this iPhone.", "\(org) erlaubt keine Deploys von diesem iPhone.") }
            if let p = project, blocked(p) { return L("\(org) does not allow deploying \(p) from an iPhone.", "\(org) erlaubt nicht, \(p) vom iPhone zu deployen.") }
            if let p = project, readOnly(p) { return L("\(org) set \(p) to look only on an iPhone.", "\(org) hat \(p) auf dem iPhone auf „nur ansehen“ gestellt.") }
            if case .bulkDeploy(let n) = action, let m = maxBulkDeploy, n > m {
                return L("\(org) allows at most \(m) projects at once.", "\(org) erlaubt höchstens \(m) Projekte auf einmal.")
            }
            if !targetAllowed(target) {
                return target.lowercased() == "production"
                    ? L("\(org) allows only preview deploys from this iPhone.", "\(org) erlaubt von diesem iPhone nur Preview-Deploys.")
                    : L("\(org) does not allow \(target) deploys from this iPhone.", "\(org) erlaubt keine \(target)-Deploys von diesem iPhone.")
            }
            if let now, target.lowercased() == "production" {
                if let w = workHours, !TeamRules.windowOpen([w], now: now, local: zone) {
                    return L("\(org) allows production deploys from the iPhone only \(TeamRules.says(w)).",
                             "\(org) erlaubt Produktions-Deploys vom iPhone nur \(TeamRules.says(w)).")
                }
                let f = freezes ?? Freeze.timeline(mdm: freezeCalendar ?? [], team: [], macUntil: nil, now: now)
                if case .refused(let why) = Freeze.check(target: target, spans: f.spans, unreadable: f.unreadable, now: now,
                                                         breakGlassReason: breakGlassReason, zone: zone) { return why }
            }
        case .rollback:
            if allowRollbackFromPhone == false { return L("\(org) does not allow rollbacks from this iPhone.", "\(org) erlaubt keine Rollbacks von diesem iPhone.") }
            if let p = project, blocked(p) || readOnly(p) { return L("\(org) does not allow rolling back \(p) from an iPhone.", "\(org) erlaubt nicht, \(p) vom iPhone zurückzurollen.") }
        case .exportSettings:
            if allowSettingsExport == false { return L("\(org) does not allow exporting the settings.", "\(org) erlaubt keinen Export der Einstellungen.") }
        case .shareDiagnostics:
            if allowDiagnosticsShare == false { return L("\(org) does not allow sharing diagnostics.", "\(org) erlaubt kein Teilen der Diagnose.") }
        case .demoMode:
            if allowDemoMode == false { return L("\(org) turned the demo mode off.", "\(org) hat den Demo-Modus ausgeschaltet.") }
        case .linkMac:
            if allowMacLink == false { return L("\(org) does not allow the link to a Mac over iCloud.", "\(org) erlaubt die Verbindung zum Mac über iCloud nicht.") }
        case .macRemote:
            if allowMacRemote == false { return L("\(org) turned the Mac remote off.", "\(org) hat die Mac-Fernsteuerung ausgeschaltet.") }
        case .saveKey:
            if allowKeyEdit == false { return L("\(org) set up the keys of this iPhone; they cannot be changed here.", "\(org) hat die Schlüssel dieses iPhones eingerichtet; sie lassen sich hier nicht ändern.") }
        case .linkedKeys:
            if allowLinkedKeys == false { return L("\(org) wants a key of this iPhone's own, not the Mac's.", "\(org) möchte einen eigenen Schlüssel für dieses iPhone, nicht den des Macs.") }
        case .deleteKey:
            return nil
        case .linkQR:
            if allowQRLink == false { return L("\(org) does not allow taking keys from a QR code.", "\(org) erlaubt nicht, Schlüssel per QR-Code zu übernehmen.") }
        case .share:
            if allowShareSheet == false { return L("\(org) does not allow sharing from this app.", "\(org) erlaubt kein Teilen aus dieser App.") }
        case .feedback:
            if feedbackDisabled == true { return L("\(org) turned the feedback link off.", "\(org) hat den Feedback-Link ausgeschaltet.") }
        }
        return nil
    }

    /// Why the keys of the Mac link are not used on this phone (allowMacLink or allowLinkedKeys is off), or nil.
    var macKeysRefusal: String? { refusal(.linkMac) ?? refusal(.linkedKeys) }

    /// allowKeyEdit = false: a key that is set here is not replaced. A missing one can still be entered (set-up), and
    /// removing stays possible.
    func keyEditRefusal(_ changes: [(old: String?, new: String)]) -> String? {
        let replaces = changes.contains { change in
            let new = change.new.trimmingCharacters(in: .whitespacesAndNewlines)
            return !(change.old ?? "").isEmpty && !new.isEmpty && new != change.old
        }
        return replaces ? refusal(.saveKey) : nil
    }

    // MARK: Feedback to the MDM

    /// What the app reports back (com.apple.feedback.managed): state, never names, logins or keys.
    /// keyAgeDaysMax: the oldest key's age; auditChainOK: whether the audit log's chain holds; policyViolations: PolicyCheck codes.
    /// security: the items of the security self-test; only its traffic light and the ids of what is not green are sent,
    /// never the titles or details (they can name a provider or a number of days).
    static func feedback(config: ManagedConfig, appVersion: String, appBuild: String? = nil, keysSet: [String], oldestKeyDays: Int?, now: Date,
                         soonestKeyEnd: Date? = nil, auditChainOK: Bool? = nil, violations: [String] = [],
                         security: [SecurityCheck.Item] = []) -> [String: Any] {
        var f: [String: Any] = [
            "appVersion": String(appVersion.prefix(20)),
            "versionOK": config.versionOK(appVersion, build: appBuild),
            "providersWithKey": keysSet.map { $0.lowercased() }.filter { providers.contains($0) }.sorted(),
            "configProblems": config.problems.count,
            "unknownKeys": config.unknown.prefix(20).map { String($0.prefix(60)) },
            "reportedAt": ISO8601DateFormatter().string(from: now),
            "policyViolations": Array(Set(violations.filter { $0.range(of: #"^DC-P[0-9]{3}$"#, options: .regularExpression) != nil })).sorted(),
        ]
        if !security.isEmpty {
            f["securityCheck"] = ["green", "yellow", "red"][SecurityCheck.light(security).rawValue]
            f["securityFindings"] = security.filter { $0.light != .green }.map(\.id).sorted()
        }
        if let b = appBuild, !b.isEmpty { f["appBuild"] = String(b.prefix(20)) }
        if let a = auditChainOK { f["auditChainOK"] = a }
        if let d = oldestKeyDays {
            f["keyAgeDaysMax"] = d
            if let m = config.keyMaxAgeDays { f["keyTooOld"] = d > m }
        }
        // The soonest end of a key (GitHub fine-grained, Vercel), in whole days: the IT sees a key about to stop working.
        if let e = soonestKeyEnd { f["keyEndsInDays"] = KeyPolicy.daysLeft(e, now: now) }
        return f
    }
}
