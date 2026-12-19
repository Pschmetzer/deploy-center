// Deploy Center for iPhone — the demo mode "company" (IDEEN-74 U 1231): a managed configuration, a team file with roles,
// a freeze and approvals, and what the policy says for each demo project, so screenshots and a sales talk show the
// enterprise parts without a real account. Made-up names only (example.com, the demo projects of Demo.swift). Pure:
// ios/Tests/team-rules.sh checks it on Linux.

import Foundation

enum DemoEnterprise {
    static let organization = "Example Corp"

    /// What an MDM would send (AppConfig). Read with ManagedConfig.read, it has no problems.
    static let managed: [String: Any] = [
        "organizationName": organization, "supportURL": "https://it.example.com/deploys", "role": "deployer",
        "requireAppLock": true, "allowRollbackFromPhone": true, "maxBulkDeploy": 5, "notificationPreview": "counts",
        "blockedProjects": ["Billing-*"],
    ]

    /// The team file (deploy-center.json) of the demo repos: two approvals, a freeze for one project, roles from teams.
    static let teamFile = #"""
    {
      "approvals": 2,
      "window": { "days": ["mon", "tue", "wed", "thu", "fri"], "from": "08:00", "to": "18:00", "tz": "Europe/Berlin" },
      "requireTicket": true,
      "projects": {
        "Atlas-214": { "approvals": 2 },
        "Harbor-307": { "freeze": { "from": "2026-12-22", "to": "2027-01-02", "reason": "Year end" } },
        "Nova-820": { "approvals": 2 }
      },
      "roles": { "@example/release": "deployer", "@example/all": "viewer" },
      "exceptions": [{ "project": "Atlas-214", "rule": "ticket", "until": "2099-01-01", "reason": "Demo" }]
    }
    """#

    /// One demo row: a project, an action and the facts the screen shows it with.
    struct Row: Equatable {
        var project: String
        var kind: Policy.Kind
        var facts: Policy.Facts
        var decision: Policy.Decision { Policy.combine(facts) }
    }

    /// The rows the demo shows: one allowed deploy and one refusal for each kind of rule (freeze, approvals, MDM, window).
    static func rows() -> [Row] {
        func f(_ k: Policy.Kind, _ set: (inout Policy.Facts) -> Void) -> Policy.Facts { var x = Policy.Facts(); x.kind = k; set(&x); return x }
        return [
            Row(project: "Atlas-214", kind: .deploy, facts: f(.deploy) { $0.need = 2; $0.have = 2; $0.ticketRequired = true; $0.excepted = ["ticket"] }),
            Row(project: "Harbor-307", kind: .deploy, facts: f(.deploy) { $0.freeze = true; $0.need = 2; $0.have = 2 }),
            Row(project: "Harbor-307", kind: .preview, facts: f(.preview) { $0.freeze = true }),
            Row(project: "Nova-820", kind: .deploy, facts: f(.deploy) { $0.need = 2; $0.have = 1; $0.ticketRequired = true; $0.ticketPresent = true }),
            Row(project: "Billing-512", kind: .deploy, facts: f(.deploy) { $0.mdmBlocked = true }),
            Row(project: "Nova-820", kind: .rollback, facts: f(.rollback) { $0.windowOpen = false }),
        ]
    }
}
