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
    var allowDeployFromPhone: Bool?
    var allowRollbackFromPhone: Bool?
    var allowSettingsExport: Bool?
    var allowDiagnosticsShare: Bool?
    var hideProjectNames: Bool?
    var allowSpotlight: Bool?
    var allowMacLink: Bool?
    var allowDemoMode: Bool?
    var allowedProviders: [String]?
    var vercelTeamIds: [String]?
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
    /// Only accounts whose e-mail address is in one of these domains (IDEEN-74 H 583): a private account is refused.
    var allowedEmailDomains: [String]?
    /// Keys that were set but could not be used, with why (for the settings page and the MDM feedback).
    var problems: [String] = []
    /// Keys this version does not know (a newer profile, or a typo).
    var unknown: [String] = []

    /// Every key the app reads, with its type, as ios/Config/managed-app-config.xml must list them.
    static let keys: [(name: String, type: String)] = [
        ("organizationName", "string"), ("supportURL", "string"), ("role", "string"),
        ("requireAppLock", "boolean"), ("maxLockGraceMinutes", "integer"), ("biometricsOnly", "boolean"),
        ("strictKeyProtection", "boolean"), ("allowDeployFromPhone", "boolean"), ("allowRollbackFromPhone", "boolean"),
        ("allowSettingsExport", "boolean"), ("allowDiagnosticsShare", "boolean"), ("hideProjectNames", "boolean"),
        ("allowSpotlight", "boolean"), ("allowMacLink", "boolean"), ("allowDemoMode", "boolean"),
        ("allowedProviders", "string[]"), ("vercelTeamIds", "string[]"), ("githubOrgs", "string[]"), ("blockedProjects", "string[]"),
        ("keyMaxAgeDays", "integer"), ("maxBulkDeploy", "integer"), ("undoWindowMinSeconds", "integer"),
        ("minimumAppVersion", "string"), ("notificationPreview", "string"),
        ("githubFineGrainedOnly", "boolean"), ("allowLinkedKeys", "boolean"), ("githubOAuthClientId", "string"), ("allowKeyEdit", "boolean"),
        ("allowedLinkHosts", "string[]"),
        ("allowedEmailDomains", "string[]"),
    ]
    static let providers = ["vercel", "render", "github"]
    static let previews = ["none", "counts", "full"]

    var isManaged: Bool { self != ManagedConfig() }
    /// What the MDM set for this app now (an empty configuration when none).
    static var current: ManagedConfig { read(UserDefaults.standard.dictionary(forKey: defaultsKey)) }

    // MARK: Reading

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
        c.allowDeployFromPhone = bool("allowDeployFromPhone")
        c.allowRollbackFromPhone = bool("allowRollbackFromPhone")
        c.allowSettingsExport = bool("allowSettingsExport")
        c.allowDiagnosticsShare = bool("allowDiagnosticsShare")
        c.hideProjectNames = bool("hideProjectNames")
        c.allowSpotlight = bool("allowSpotlight")
        c.allowMacLink = bool("allowMacLink")
        c.allowDemoMode = bool("allowDemoMode")
        c.allowedProviders = list("allowedProviders", allowed: providers)
        c.vercelTeamIds = list("vercelTeamIds")
        c.githubOrgs = list("githubOrgs").map { $0.map { $0.lowercased() } }
        c.blockedProjects = list("blockedProjects")
        c.keyMaxAgeDays = int("keyMaxAgeDays", 1...3650)
        c.maxBulkDeploy = int("maxBulkDeploy", 1...500)
        c.undoWindowMinSeconds = int("undoWindowMinSeconds", 0...30)
        if let v = text("minimumAppVersion", max: 20) {
            if version(v) != nil { c.minimumAppVersion = v } else { c.problems.append("minimumAppVersion: must look like 1.2 or 1.2.3") }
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
        if let l = list("allowedEmailDomains") {
            let bad = l.filter { AccountIdentity.domain(ofEmail: "x@" + $0) == nil }
            if bad.isEmpty { c.allowedEmailDomains = l.map { $0.lowercased() } } else { c.problems.append("allowedEmailDomains: \(bad.joined(separator: ", ")) is not a domain") }
        }
        c.problems.sort()
        return c
    }

    // MARK: The effective values (managed only tightens)

    /// The lock on open: on when the person or the MDM turns it on.
    func appLock(user: Bool) -> Bool { user || requireAppLock == true }
    /// The grace time before the lock comes back: the shorter of the person's and the MDM's.
    func lockGrace(user: Int) -> Int { min(user, maxLockGraceMinutes ?? user) }
    func biometrics(user: Bool) -> Bool { user || biometricsOnly == true }
    func strictKeys(user: Bool) -> Bool { user || strictKeyProtection == true }
    func hideNames(user: Bool) -> Bool { user || hideProjectNames == true }
    func spotlight(user: Bool) -> Bool { user && allowSpotlight != false }
    func undoSeconds(user: Int) -> Int { max(user, undoWindowMinSeconds ?? 0) }
    /// The notification preview: the stricter of the person's choice and the MDM's.
    func preview(user: String) -> String {
        let order = ["none": 0, "counts": 1, "full": 2]
        guard let m = notificationPreview else { return user }
        return (order[m] ?? 2) < (order[user] ?? 2) ? m : user
    }

    /// Whether this version is at least <minimumAppVersion> (nil: no minimum).
    func versionOK(_ current: String) -> Bool {
        guard let m = minimumAppVersion.flatMap(Self.version) else { return true }
        guard let c = Self.version(current) else { return false }
        return c.lexicographicallyPrecedes(m) == false
    }

    static func version(_ s: String) -> [Int]? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(p.count) else { return nil }
        let n = p.compactMap { Int($0) }
        guard n.count == p.count, n.allSatisfy({ $0 >= 0 }) else { return nil }
        return n + Array(repeating: 0, count: 3 - n.count)
    }

    /// A project name matched against blockedProjects: the exact name (any case), or a prefix ending in "*".
    func blocked(_ project: String) -> Bool {
        (blockedProjects ?? []).contains { p in
            p.hasSuffix("*") ? project.lowercased().hasPrefix(p.dropLast().lowercased()) : project.lowercased() == p.lowercased()
        }
    }

    func providerAllowed(_ provider: String) -> Bool { allowedProviders.map { $0.contains(provider.lowercased()) } ?? true }
    func teamAllowed(_ vercelTeam: String) -> Bool { vercelTeamIds.map { $0.contains(vercelTeam) } ?? true }
    /// "acme/shop" against githubOrgs (any case).
    func repoAllowed(_ repo: String) -> Bool {
        guard let orgs = githubOrgs else { return true }
        return orgs.contains(String(repo.split(separator: "/").first ?? "").lowercased())
    }

    enum Action: Equatable {
        case deploy, rollback, bulkDeploy(Int), exportSettings, shareDiagnostics, demoMode, linkMac
        /// Saving or replacing a key, using keys that came with the Mac link. Deleting a key is never refused (an emergency).
        case saveKey, linkedKeys, deleteKey
        /// Starts, stops or switches something on a host.
        var changesAHost: Bool { switch self { case .deploy, .rollback, .bulkDeploy: return true; default: return false } }
    }

    /// Why the MDM does not allow <action> (on <project>), or nil when it does. Rollback is a deploy's way back: allowed
    /// unless turned off on its own, even when deploys from the phone are off.
    func refusal(_ action: Action, project: String? = nil) -> String? {
        let org = organizationName ?? L("your organization", "deine Organisation")
        if role == .viewer, action.changesAHost {
            return L("\(org) set this iPhone to look only.", "\(org) hat dieses iPhone auf „nur ansehen“ gestellt.")
        }
        switch action {
        case .deploy, .bulkDeploy:
            if allowDeployFromPhone == false { return L("\(org) does not allow deploys from this iPhone.", "\(org) erlaubt keine Deploys von diesem iPhone.") }
            if let p = project, blocked(p) { return L("\(org) does not allow deploying \(p) from an iPhone.", "\(org) erlaubt nicht, \(p) vom iPhone zu deployen.") }
            if case .bulkDeploy(let n) = action, let m = maxBulkDeploy, n > m {
                return L("\(org) allows at most \(m) projects at once.", "\(org) erlaubt höchstens \(m) Projekte auf einmal.")
            }
        case .rollback:
            if allowRollbackFromPhone == false { return L("\(org) does not allow rollbacks from this iPhone.", "\(org) erlaubt keine Rollbacks von diesem iPhone.") }
            if let p = project, blocked(p) { return L("\(org) does not allow rolling back \(p) from an iPhone.", "\(org) erlaubt nicht, \(p) vom iPhone zurückzurollen.") }
        case .exportSettings:
            if allowSettingsExport == false { return L("\(org) does not allow exporting the settings.", "\(org) erlaubt keinen Export der Einstellungen.") }
        case .shareDiagnostics:
            if allowDiagnosticsShare == false { return L("\(org) does not allow sharing diagnostics.", "\(org) erlaubt kein Teilen der Diagnose.") }
        case .demoMode:
            if allowDemoMode == false { return L("\(org) turned the demo mode off.", "\(org) hat den Demo-Modus ausgeschaltet.") }
        case .linkMac:
            if allowMacLink == false { return L("\(org) does not allow the link to a Mac over iCloud.", "\(org) erlaubt die Verbindung zum Mac über iCloud nicht.") }
        case .saveKey:
            if allowKeyEdit == false { return L("\(org) set up the keys of this iPhone; they cannot be changed here.", "\(org) hat die Schlüssel dieses iPhones eingerichtet; sie lassen sich hier nicht ändern.") }
        case .linkedKeys:
            if allowLinkedKeys == false { return L("\(org) wants a key of this iPhone's own, not the Mac's.", "\(org) möchte einen eigenen Schlüssel für dieses iPhone, nicht den des Macs.") }
        case .deleteKey:
            return nil
        }
        return nil
    }

    // MARK: Feedback to the MDM

    /// What the app reports back (com.apple.feedback.managed): state, never names, logins or keys.
    static func feedback(config: ManagedConfig, appVersion: String, keysSet: [String], oldestKeyDays: Int?, now: Date,
                         soonestKeyEnd: Date? = nil) -> [String: Any] {
        var f: [String: Any] = [
            "appVersion": String(appVersion.prefix(20)),
            "versionOK": config.versionOK(appVersion),
            "providersWithKey": keysSet.map { $0.lowercased() }.filter { providers.contains($0) }.sorted(),
            "configProblems": config.problems.count,
            "unknownKeys": config.unknown.prefix(20).map { String($0.prefix(60)) },
            "reportedAt": ISO8601DateFormatter().string(from: now),
        ]
        if let d = oldestKeyDays {
            f["oldestKeyDays"] = d
            if let m = config.keyMaxAgeDays { f["keyTooOld"] = d > m }
        }
        // The soonest end of a key (GitHub fine-grained, Vercel), in whole days: the IT sees a key about to stop working.
        if let e = soonestKeyEnd { f["keyEndsInDays"] = KeyPolicy.daysLeft(e, now: now) }
        return f
    }
}
