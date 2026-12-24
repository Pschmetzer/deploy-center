// Checks of ios/App/ManagedConfig.swift: what a company's MDM sets, read and applied (only tightening). Called from
// main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runManagedConfigTests() {
    let none = ManagedConfig.read(nil)
    check(!none.isManaged && none.problems.isEmpty, "managed: nothing set is not managed")
    check(none.refusal(.deploy) == nil && none.versionOK("1.0"), "managed: nothing set allows everything")

    let strict = ManagedConfig.read([
        "organizationName": "Acme IT", "supportURL": "https://help.example.com/deploy", "role": "Deployer",
        "requireAppLock": true, "maxLockGraceMinutes": 1, "biometricsOnly": true, "allowDeployFromPhone": true,
        "allowRollbackFromPhone": true, "allowSettingsExport": false, "allowDiagnosticsShare": false, "hideProjectNames": true,
        "allowSpotlight": false, "allowMacLink": false, "allowMacRemote": false, "allowDemoMode": false, "allowedProviders": ["Vercel", "github"],
        "vercelTeamIds": ["team_acme"], "githubOrgs": ["Acme"], "blockedProjects": ["billing", "shop-*"],
        "keyMaxAgeDays": 90, "maxBulkDeploy": 3, "undoWindowMinSeconds": 5, "minimumAppVersion": "1.4",
        "notificationPreview": "counts",
    ])
    check(strict.problems.isEmpty && strict.unknown.isEmpty, "managed: a full profile reads without problems \(strict.problems)")
    check(strict.isManaged && strict.organizationName == "Acme IT" && strict.role == .deployer, "managed: texts and the role (any case)")
    check(strict.allowedProviders == ["vercel", "github"] && strict.githubOrgs == ["acme"], "managed: lists, lower case where it is a name of ours or GitHub's")

    // Only tightening
    check(strict.appLock(user: false) && strict.appLock(user: true), "managed: the lock cannot be turned off")
    check(strict.lockGrace(user: 5) == 1 && strict.lockGrace(user: 0) == 0, "managed: the grace is the shorter one")
    check(strict.biometrics(user: false) && strict.hideNames(user: false), "managed: Face ID only and hidden names stick")
    check(!strict.spotlight(user: true) && !none.spotlight(user: false) && none.spotlight(user: true), "managed: Spotlight off wins, on follows the person")
    check(strict.undoSeconds(user: 0) == 5 && strict.undoSeconds(user: 10) == 10, "managed: the undo window is the longer one")
    check(strict.preview(user: "full") == "counts" && strict.preview(user: "none") == "none" && none.preview(user: "full") == "full",
          "managed: the stricter notification preview")
    check(ManagedConfig.read(["requireAppLock": false]).appLock(user: true), "managed: false does not turn the person's lock off")

    // The Mac remote (RemoteLog.swift): off by the MDM, else a deploy, rollback or free command as a direct one
    let verb = { (n: String) in RemoteVerb.named(n)! }
    let all = Roles.effective([]), looker = Roles.effective([(.local, .viewer)]), oncall = Roles.effective([(.local, .emergency)])
    check(Roles.remoteRefusal(verb("status"), all, managed: strict)?.contains("Acme IT") == true && Roles.remoteRefusal(verb("status"), looker, managed: none) == nil,
          "managed: the Mac remote off stops every command; a viewer still looks")
    check(["deploy", "rollback", "shell.run"].allSatisfy { Roles.remoteRefusal(verb($0), project: "shop", looker, managed: none) != nil && Roles.remoteRefusal(verb($0), project: "shop", all, managed: none) == nil }
          && Roles.remoteRefusal(verb("rollback"), project: "shop", oncall, managed: none) == nil && Roles.remoteRefusal(verb("deploy"), project: "shop", oncall, managed: none) != nil,
          "remote: the role holds a deploy, a rollback and a free command")
    check(Roles.remoteRefusal(verb("deploy"), project: "vercel:billing", all, managed: ManagedConfig.read(["blockedProjects": ["billing"]])) != nil
          && Roles.remoteRefusal(verb("deploy"), project: "shop", all, managed: ManagedConfig.read(["freezeCalendar": ["2000-01-01/2999-01-01"]])) != nil,
          "remote: a blocked project and a freeze of the MDM")
    let two = [PhoneProject(provider: .vercel, id: "prj_1", name: "billing"), PhoneProject(provider: .render, id: "srv-2", name: "billing")]
    check(Roles.remoteProjects("prj_1", in: two).map(\.id) == ["prj_1"] && Roles.remoteProjects("render:Billing", in: two).map(\.id) == ["srv-2"]
          && Roles.remoteProjects("billing", in: two).count == 2 && Roles.remoteProjects("shop", in: two).isEmpty && Roles.remoteProjects(nil, in: two).isEmpty,
          "remote: an id or a host before the name is the listed project")

    // What may be done
    check(strict.refusal(.deploy, project: "api") == nil, "managed: a deploy of an allowed project")
    check(strict.refusal(.deploy, project: "Billing")?.contains("Acme IT") == true, "managed: a blocked project (any case), with the organization")
    check(strict.refusal(.deploy, project: "shop-web") != nil && strict.refusal(.deploy, project: "shopweb") == nil, "managed: a blocked prefix")
    check(strict.refusal(.rollback, project: "shop-web") != nil, "managed: a blocked project is not rolled back from the phone either")
    check(strict.refusal(.bulkDeploy(3)) == nil && strict.refusal(.bulkDeploy(4)) != nil, "managed: at most maxBulkDeploy at once")
    check(strict.refusal(.exportSettings) != nil && strict.refusal(.shareDiagnostics) != nil && strict.refusal(.demoMode) != nil
          && strict.refusal(.linkMac) != nil, "managed: export, diagnostics, demo and Mac link off")
    let viewer = ManagedConfig.read(["role": "viewer"])
    check(viewer.refusal(.deploy) != nil && viewer.refusal(.rollback) != nil && viewer.refusal(.bulkDeploy(1)) != nil
          && viewer.refusal(.exportSettings) == nil, "managed: a viewer changes nothing on a host")
    check(viewer.refusal(.deploy)?.contains("your organization") == true, "managed: without a name, \"your organization\"")
    let noDeploy = ManagedConfig.read(["allowDeployFromPhone": false])
    check(noDeploy.refusal(.deploy) != nil && noDeploy.refusal(.rollback) == nil, "managed: deploys off keeps the rollback (the way back)")
    check(ManagedConfig.read(["allowRollbackFromPhone": false]).refusal(.rollback) != nil, "managed: rollbacks off on their own")

    // Accounts and repos
    check(strict.providerAllowed("Vercel") && !strict.providerAllowed("render") && none.providerAllowed("render"), "managed: allowed providers")
    check(strict.teamAllowed("team_acme") && !strict.teamAllowed("team_other"), "managed: Vercel teams")
    check(strict.repoAllowed("ACME/shop") && !strict.repoAllowed("someone/shop") && none.repoAllowed("x/y"), "managed: GitHub owners")

    // Versions
    check(strict.versionOK("1.4") && strict.versionOK("1.4.1") && strict.versionOK("2.0") && !strict.versionOK("1.3.9"), "managed: the minimum version")
    check(!strict.versionOK("beta"), "managed: a version that cannot be read is too old")
    check(ManagedConfig.version("1.10.2")! == [1, 10, 2] && ManagedConfig.version("1") == nil && ManagedConfig.version("1.2.3.4") == nil, "managed: version numbers")

    // Wrong values are named, not used
    let bad = ManagedConfig.read([
        "requireAppLock": "yes", "maxLockGraceMinutes": 120, "role": "owner", "allowedProviders": ["vercel", "netlify"],
        "supportURL": "http://help.example.com", "minimumAppVersion": "latest", "notificationPreview": "some",
        "keyMaxAgeDays": true, "organizationName": "", "githubOrgs": [1, 2], "apiToken": "x",
    ])
    check(bad.requireAppLock == nil && bad.maxLockGraceMinutes == nil && bad.role == nil && bad.allowedProviders == nil
          && bad.supportURL == nil && bad.minimumAppVersion == nil && bad.notificationPreview == nil && bad.keyMaxAgeDays == nil
          && bad.organizationName == nil && bad.githubOrgs == nil, "managed: wrong values are ignored")
    check(bad.problems.count == 10, "managed: each wrong value is named (\(bad.problems.count): \(bad.problems))")
    check(bad.unknown == ["apiToken"], "managed: an unknown key is listed, its value never read")
    check(bad.problems.contains { $0.hasPrefix("allowedProviders:") && $0.contains("netlify") }, "managed: the provider that is not allowed is named")
    check(ManagedConfig.read(["maxBulkDeploy": 2.5]).maxBulkDeploy == nil, "managed: 2.5 is not a whole number")
    check(ManagedConfig.read(["allowedProviders": "vercel, render"]).allowedProviders == ["vercel", "render"], "managed: a comma-separated list")
    check(ManagedConfig.read(["supportURL": "mailto:it@example.com"]).supportURL != nil, "managed: a mailto support address")
    check(ManagedConfig.read(["supportURL": "https://user@help.example.com"]).supportURL == nil, "managed: no user in the support address")
    check(ManagedConfig.read(["organizationName": "Acme\u{202E}IT"]).organizationName == nil, "managed: no control characters in texts")

    // Feedback to the MDM: state only
    let now = ISO8601DateFormatter().date(from: "2027-01-04T10:00:00Z")!
    let fb = ManagedConfig.feedback(config: strict, appVersion: "1.3.0", keysSet: ["Vercel", "github", "other"], oldestKeyDays: 120, now: now)
    check(fb["versionOK"] as? Bool == false && fb["keyTooOld"] as? Bool == true && fb["keyAgeDaysMax"] as? Int == 120,
          "managed feedback: version and key age")
    check(fb["providersWithKey"] as? [String] == ["github", "vercel"], "managed feedback: only the providers, no keys")
    check(fb["reportedAt"] as? String == "2027-01-04T10:00:00Z", "managed feedback: when")
    check(Set(fb.keys) == ["appVersion", "versionOK", "providersWithKey", "configProblems", "unknownKeys", "reportedAt", "keyAgeDaysMax", "keyTooOld",
                           "policyViolations"], "managed feedback: nothing else")
    let fb2 = ManagedConfig.feedback(config: strict, appVersion: "1.4", keysSet: [], oldestKeyDays: nil, now: now, auditChainOK: false,
                                     violations: ["DC-P003", "DC-P001", "DC-P003", "shop-web"])
    check(fb2["auditChainOK"] as? Bool == false && fb2["policyViolations"] as? [String] == ["DC-P001", "DC-P003"] && fb2["keyAgeDaysMax"] == nil,
          "managed feedback: the audit chain and the policy codes (codes only, once each)")
    let items = [SecurityCheck.Item(id: "passcode", light: .green, title: "a", detail: "b"),
                 SecurityCheck.Item(id: "os", light: .red, title: "iOS 1", detail: "old"),
                 SecurityCheck.Item(id: "keys", light: .yellow, title: "Old keys: vercel", detail: "x")]
    let fb3 = ManagedConfig.feedback(config: strict, appVersion: "1.4", keysSet: [], oldestKeyDays: nil, now: now, security: items)
    check(fb3["securityCheck"] as? String == "red" && fb3["securityFindings"] as? [String] == ["keys", "os"],
          "managed feedback: the security check's light and the ids that are not green, no texts")
    check(fb["securityCheck"] == nil && fb["securityFindings"] == nil, "managed feedback: no security check, no field")
}
