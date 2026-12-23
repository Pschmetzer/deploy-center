// Deploy Center for iPhone — The policy check: the managed configuration (MDM) against the state of this phone, as a
// list of violations with a stable code (DC-P001 …, docs/MDM.md lists them), a text with what to do, and a severity.
// "block" turns the deploy and rollback buttons off until it is fixed; "warn" shows a banner. The codes go to the MDM
// in the managed feedback (ManagedConfig.feedback), never names or keys. Foundation only, so ios/Tests checks it.

import Foundation

enum PolicyCheck {
    enum Severity: String, Equatable { case warn, block }

    struct Violation: Equatable {
        var code: String
        var severity: Severity
        var text: String
    }

    /// What the phone knows about itself; nil is unknown and never a violation.
    struct State: Equatable {
        var appVersion: String
        /// CFBundleVersion, for a minimum that names a build. Last and optional.
        var appBuild: String? = nil
        var osVersion: String?
        /// The age in days of each provider's key ("vercel": 12).
        var keyAgeDays: [String: Int] = [:]
        var hasPasscode: Bool?
        var hasBiometrics: Bool?
        var jailbreakSuspect: Bool?
        var appLockOn: Bool?
        /// false: the GitHub key is a classic token (ghp_), not a fine-grained one (github_pat_).
        var githubFineGrained: Bool?
        var auditChainOK: Bool?
        /// The Vercel teams and Render owners the keys reach, to compare with vercelTeamIds and renderOwnerIds.
        var vercelTeams: [String] = []
        var renderOwners: [String] = []
    }

    /// Every code with its meaning (English), as docs/MDM.md lists them; check-managed-config.py holds both together.
    static let codes: [(code: String, meaning: String)] = [
        ("DC-P001", "app version below minimumAppVersion"),
        ("DC-P002", "iOS version below minimumOSVersion"),
        ("DC-P003", "a key older than keyMaxAgeDays"),
        ("DC-P004", "no device passcode"),
        ("DC-P005", "signs of a jailbroken device"),
        ("DC-P006", "classic GitHub token while githubFineGrainedOnly is on"),
        ("DC-P007", "a key for a provider that allowedProviders leaves out"),
        ("DC-P008", "the audit log's chain is broken"),
        ("DC-P009", "managed settings with wrong values"),
        ("DC-P010", "biometricsOnly without Face ID or Touch ID set up"),
        ("DC-P011", "a key reaches a Vercel team or Render owner outside the allowed ones"),
        ("DC-P012", "requireAppLock is on, the lock is not active yet"),
    ]

    static func run(_ c: ManagedConfig, _ s: State) -> [Violation] {
        var v: [Violation] = []
        func add(_ code: String, _ sev: Severity, _ en: String, _ de: String) { v.append(Violation(code: code, severity: sev, text: L(en, de))) }
        if !c.versionOK(s.appVersion, build: s.appBuild) {
            add("DC-P001", .block, "This app is older than \(c.minimumAppVersion ?? "") that your organization asks for. Update it in the App Store.",
                "Diese App ist älter als die von deiner Organisation verlangte \(c.minimumAppVersion ?? ""). Aktualisiere sie im App Store.")
        }
        if let os = s.osVersion, !c.osOK(os) {
            add("DC-P002", .block, "iOS \(os) is older than \(c.minimumOSVersion ?? ""). Install the update in Settings › General › Software Update.",
                "iOS \(os) ist älter als \(c.minimumOSVersion ?? ""). Installiere das Update unter Einstellungen › Allgemein › Softwareupdate.")
        }
        if let m = c.keyMaxAgeDays {
            for (p, d) in s.keyAgeDays.sorted(by: { $0.key < $1.key }) where d > m {
                add("DC-P003", .warn, "The \(p) key is \(d) days old (allowed: \(m)). Make a new one at \(p) and replace it here.",
                    "Der \(p)-Schlüssel ist \(d) Tage alt (erlaubt: \(m)). Erstelle bei \(p) einen neuen und ersetze ihn hier.")
            }
        }
        if s.hasPasscode == false {
            add("DC-P004", .block, "This iPhone has no passcode, so nothing protects the keys. Set one in Settings › Face ID & Passcode.",
                "Dieses iPhone hat keinen Code, also schützt nichts die Schlüssel. Lege einen fest unter Einstellungen › Face ID & Code.")
        }
        if s.jailbreakSuspect == true {
            add("DC-P005", c.jailbreakPolicy == "block" ? .block : .warn,
                "This iPhone shows signs of a jailbreak; other apps may read the keys. Ask your IT.",
                "Dieses iPhone zeigt Anzeichen eines Jailbreaks; andere Apps könnten die Schlüssel lesen. Frag deine IT.")
        }
        if c.githubFineGrainedOnly == true, s.githubFineGrained == false {
            add("DC-P006", .block, "Your organization asks for a fine-grained GitHub token (github_pat_…). Replace the classic one.",
                "Deine Organisation verlangt einen fein granularen GitHub-Token (github_pat_…). Ersetze den klassischen.")
        }
        for p in s.keyAgeDays.keys.sorted() where !c.providerAllowed(p) {
            add("DC-P007", .warn, "A \(p) key is stored, but your organization does not allow \(p). It is not used; remove it.",
                "Ein \(p)-Schlüssel ist gespeichert, aber deine Organisation erlaubt \(p) nicht. Er wird nicht benutzt; entferne ihn.")
        }
        if s.auditChainOK == false {
            add("DC-P008", .warn, "The audit log on this iPhone was changed outside the app. Export it and tell your IT.",
                "Das Audit-Log auf diesem iPhone wurde außerhalb der App geändert. Exportiere es und sag deiner IT Bescheid.")
        }
        if !c.problems.isEmpty {
            add("DC-P009", .warn, "\(c.problems.count) managed settings have wrong values and are ignored. Your IT sees them in the diagnostics.",
                "\(c.problems.count) verwaltete Einstellungen haben falsche Werte und werden ignoriert. Deine IT sieht sie in der Diagnose.")
        }
        if c.biometricsOnly == true, s.hasBiometrics == false {
            add("DC-P010", .block, "Your organization asks for Face ID or Touch ID to deploy. Set it up in Settings.",
                "Deine Organisation verlangt Face ID oder Touch ID zum Deployen. Richte es in den Einstellungen ein.")
        }
        let teams = s.vercelTeams.filter { !c.teamAllowed($0) } + s.renderOwners.filter { !c.ownerAllowed($0) }
        if !teams.isEmpty {
            add("DC-P011", .warn, "Your key also reaches \(teams.count) team(s) your organization does not list; they are hidden here.",
                "Dein Schlüssel erreicht auch \(teams.count) Team(s), die deine Organisation nicht freigibt; sie sind hier ausgeblendet.")
        }
        if c.requireAppLock == true, s.appLockOn == false {
            add("DC-P012", .warn, "Your organization requires the app lock; it is on from the next start.",
                "Deine Organisation verlangt die App-Sperre; sie gilt ab dem nächsten Start.")
        }
        return v
    }

    /// Whether the deploy and rollback buttons are off.
    static func blocks(_ v: [Violation]) -> Bool { v.contains { $0.severity == .block } }
    /// The codes for the MDM feedback.
    static func codes(of v: [Violation]) -> [String] { Array(Set(v.map(\.code))).sorted() }
    /// The most urgent one for the banner: a block before a warning, then by code.
    static func banner(_ v: [Violation]) -> Violation? {
        v.min { ($0.severity == .block ? 0 : 1, $0.code) < ($1.severity == .block ? 0 : 1, $1.code) }
    }
    /// A classic GitHub token starts with ghp_ (or gho_, ghu_ …), a fine-grained one with github_pat_. nil: cannot tell.
    static func fineGrained(githubKey: String) -> Bool? {
        if githubKey.hasPrefix("github_pat_") { return true }
        if githubKey.range(of: #"^gh[pousr]_"#, options: .regularExpression) != nil { return false }
        return nil
    }
}

// MARK: Profile fulfilment

/// How far a project's team file meets a profile (small, agency, regulated). The points are docs/policy-profiles.json
/// (ios/Tests holds the two together, and every `deploys policy template` meets its own profile). A recommendation, not a
/// certification, and only a view: it blocks nothing. It reads the team file alone, not what the MDM adds on the phone.
extension PolicyCheck {
    enum Profile: String, CaseIterable {
        case small, agency, regulated
        var title: String {
            switch self {
            case .small: L("small", "klein")
            case .agency: L("agency", "Agentur")
            case .regulated: L("regulated", "reguliert")
            }
        }
        var points: [Point] {
            switch self {
            case .small: [Point("window"), Point("rollbackAllowed")]
            case .agency: [Point("approvals", atLeast: 1), Point("approvalsValidHours", atMost: 72), Point("window"), Point("bulkMax", atMost: 10)]
            case .regulated: [Point("approvals", atLeast: 1), Point("approvalsValidHours", atMost: 24), Point("blockOnChangesRequested"),
                              Point("dismissStale"), Point("requireTicket"), Point("window"), Point("freeze"), Point("iphoneHours"),
                              Point("bulkApprovals", atLeast: 2)]
            }
        }
    }

    struct Point: Equatable {
        var id: String
        var atLeast: Int?, atMost: Int?
        init(_ id: String, atLeast: Int? = nil, atMost: Int? = nil) { self.id = id; self.atLeast = atLeast; self.atMost = atMost }

        /// What the team file needs for this point.
        var text: String {
            let n = atLeast ?? atMost ?? 0
            return switch id {
            case "approvals": L("approvals: at least \(n)", "Freigaben: mindestens \(n)")
            case "approvalsValidHours": L("approvals expire after at most \(n) hours", "Freigaben verfallen nach höchstens \(n) Stunden")
            case "blockOnChangesRequested": L("“changes requested” blocks", "„Änderungen angefordert“ blockiert")
            case "dismissStale": L("a new commit voids approvals", "ein neuer Commit verwirft Freigaben")
            case "requireTicket": L("a ticket is required", "ein Ticket ist Pflicht")
            case "window": L("a deploy window", "ein Deploy-Fenster")
            case "freeze": L("a freeze period", "ein Freeze-Zeitraum")
            case "iphoneHours": L("restricted iPhone hours (or no iPhone deploys)", "eingeschränkte iPhone-Zeiten (oder keine iPhone-Deploys)")
            case "bulkMax": L("at most \(n) projects at once", "höchstens \(n) Projekte auf einmal")
            case "bulkApprovals": L("several projects at once need \(n) approvals", "mehrere Projekte auf einmal brauchen \(n) Freigaben")
            case "rollbackAllowed": L("rollback is allowed", "Rollback ist erlaubt")
            default: id
            }
        }

        fileprivate func met(_ r: TeamRules.Rules, _ x: Policy.Extras) -> Bool {
            func within(_ v: Int?) -> Bool {
                guard let v else { return false }
                return v >= (atLeast ?? v) && v <= (atMost ?? v)
            }
            return switch id {
            case "approvals": within(r.approvals)
            case "approvalsValidHours": within(r.approvalsValidHours)
            case "blockOnChangesRequested": r.blockOnChangesRequested
            case "dismissStale": r.dismissStale
            case "requireTicket": x.requireTicket
            case "window": !(r.window ?? []).isEmpty
            case "freeze": !r.freeze.isEmpty
            case "iphoneHours": !r.phoneDeploy || !(r.phoneHours ?? []).isEmpty
            case "bulkMax": within(x.bulkMax)
            case "bulkApprovals": within(x.bulkApprovals)
            case "rollbackAllowed": x.rollbackAllow && r.phoneRollback
            default: false
            }
        }
    }

    struct Fulfilment: Equatable {
        var profile: Profile
        var missing: [Point]
        var total: Int { profile.points.count }
        var met: Int { total - missing.count }
        var headline: String {
            L("Meets \(met) of \(total) points of “\(profile.title)”", "Erfüllt \(met) von \(total) Punkten von „\(profile.title)“")
        }
    }

    /// <teamFile> nil: the repository has none, so only what holds without a file is met.
    static func fulfilment(_ profile: Profile, teamFile: Data?, project: String) -> Fulfilment {
        let data = teamFile ?? Data("{}".utf8)
        let r = TeamRules.rules(for: project, in: TeamRules.parse(data)), x = Policy.extras(data, project: project)
        return Fulfilment(profile: profile, missing: profile.points.filter { !$0.met(r, x) })
    }

    /// The profile the company set (MDM complianceProfile), or all of them.
    static func shownProfiles(_ c: ManagedConfig) -> [Profile] {
        c.complianceProfile.flatMap(Profile.init(rawValue:)).map { [$0] } ?? Profile.allCases
    }
}
