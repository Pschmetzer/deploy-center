// Deploy Center for iPhone — how a GitHub organization is set up for safe deploys, as a score: two-factor sign-in
// required and used, the base permission of members, the number of owners, public repositories by members, outside
// collaborators. Counts only, never a name. What only an owner may read is "not known" and left out of the score.
// The same points as `deploys org-hygiene` (lib/x-org-hygiene.sh); both are tested against
// ios/Tests/fixtures/org-hygiene/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum OrgHygiene {
    struct Facts: Equatable {
        var org: String
        var twoFactorRequired: Bool?
        var basePermission: String?     // read, write, admin, none
        var publicReposByMembers: Bool?
        var owners: Int?
        var members: Int?
        var without2FA: Int?
        var outside: Int?
    }

    struct Check: Equatable {
        var id: String
        var points: Int
        var ok: Bool?                   // nil: not known
        var detail: String
    }

    struct Result: Equatable {
        var org: String
        var score: Int?                 // nil when nothing could be read
        var checks: [Check]
        var failing: [String] { checks.filter { $0.ok == false }.map(\.id) }
        var unknown: [String] { checks.filter { $0.ok == nil }.map(\.id) }
    }

    static let ownerOnly = L("not known (only an owner can read it)", "unbekannt (nur Inhaber können das lesen)")

    static func score(_ f: Facts) -> Result {
        let checks = [
            Check(id: "2fa-required", points: 30, ok: f.twoFactorRequired,
                  detail: f.twoFactorRequired.map { $0 ? L("two-factor sign-in is required", "Zwei-Faktor-Anmeldung ist Pflicht")
                                                         : L("two-factor sign-in is not required", "Zwei-Faktor-Anmeldung ist keine Pflicht") } ?? ownerOnly),
            Check(id: "2fa-members", points: 20, ok: f.without2FA.map { $0 == 0 },
                  detail: f.without2FA.map { $0 == 0 ? L("every member signs in with two factors", "jedes Mitglied meldet sich mit zwei Faktoren an")
                                                     : L("\($0) member(s) without two-factor sign-in", "\($0) Mitglied(er) ohne Zwei-Faktor-Anmeldung") } ?? ownerOnly),
            Check(id: "base-permission", points: 20, ok: f.basePermission.map { ["read", "none"].contains($0) },
                  detail: f.basePermission.map { L("members get \($0) access to every repository by default", "Mitglieder haben standardmäßig \($0)-Zugriff auf jedes Repository") } ?? ownerOnly),
            Check(id: "owners", points: 10, ok: f.owners.map { $0 <= 3 },
                  detail: f.owners.map { L("\($0) owner(s)", "\($0) Inhaber") } ?? L("not known", "unbekannt")),
            Check(id: "public-repos", points: 10, ok: f.publicReposByMembers.map { !$0 },
                  detail: f.publicReposByMembers.map { $0 ? L("members can create public repositories", "Mitglieder können öffentliche Repositories anlegen")
                                                          : L("members cannot create public repositories", "Mitglieder können keine öffentlichen Repositories anlegen") } ?? ownerOnly),
            Check(id: "outside", points: 10, ok: f.outside.map { $0 == 0 },
                  detail: f.outside.map { $0 == 0 ? L("no outside collaborators", "keine externen Mitarbeiter")
                                                  : L("\($0) outside collaborator(s): does each still need access?", "\($0) externe(r) Mitarbeiter: braucht jeder noch Zugriff?") } ?? ownerOnly),
        ]
        let possible = checks.filter { $0.ok != nil }.map(\.points).reduce(0, +)
        let earned = checks.filter { $0.ok == true }.map(\.points).reduce(0, +)
        return Result(org: f.org, score: possible == 0 ? nil : earned * 100 / possible, checks: checks)
    }

    /// The facts from the fixture's (and the CLI's --json) field names.
    static func facts(_ o: [String: Any]) -> Facts {
        func b(_ k: String) -> Bool? { (o[k] as? NSNumber).flatMap { String(cString: $0.objCType) == "c" ? $0.boolValue : nil } }
        func i(_ k: String) -> Int? { (o[k] as? NSNumber).flatMap { String(cString: $0.objCType) == "c" ? nil : $0.intValue } }
        return Facts(org: o["org"] as? String ?? "", twoFactorRequired: b("twoFactorRequired"), basePermission: o["basePermission"] as? String,
                     publicReposByMembers: b("publicReposByMembers"), owners: i("owners"), members: i("members"),
                     without2FA: i("without2FA"), outside: i("outside"))
    }
}
