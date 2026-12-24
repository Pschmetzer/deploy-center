// Deploy Center for iPhone — is the branch production deploys from protected? From what GitHub answers about the
// default branch: classic branch protection (its settings only an admin may read) and the rulesets that apply to it.
// "unprotected" (anyone who can push can force-push or delete it) is a problem; protected without a required pull
// request or status check is "partial". What only an admin may read is "not known" (nil), never a guess.
// The same verdict as `deploys branch-protection` (bpr_from in lib/x-branch-protection.sh); both are tested against
// ios/Tests/fixtures/branch-protection/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum BranchProtection {
    /// What GitHub said: repos/<r> (default, private), branches/<b> (protected, required checks), rules/branches/<b>
    /// (rule types) and, when protected and readable, branches/<b>/protection.
    struct Facts: Equatable {
        var repo: String
        var defaultBranch: String
        var isPrivate: Bool
        var branchProtected: Bool
        var branchChecks: Int
        var rules: [String]
        var classic: Classic?
        struct Classic: Equatable { var pullRequest: Bool; var statusChecks: Bool; var forcePush: Bool; var deletion: Bool }
    }

    enum State: String { case unprotected, partial, ok }

    enum Note: String, CaseIterable {
        case noPullRequest = "no pull request required"
        case pullRequestUnknown = "pull request rule unknown (only an admin can read it)"
        case noStatusCheck = "no status check required"
        case statusChecksUnknown = "status checks unknown (only an admin can read them)"
        case forcePushAllowed = "force pushes allowed"
        case forcePushUnknown = "force push rule unknown (only an admin can read it)"
        case deletable = "the branch can be deleted"
        case deletionUnknown = "deletion rule unknown (only an admin can read it)"

        /// The text on the screen; rawValue is the CLI's English line.
        var text: String {
            switch self {
            case .noPullRequest: return L("No pull request required", "Kein Pull Request nötig")
            case .pullRequestUnknown: return L("Pull request rule unknown (only an admin can read it)", "Pull-Request-Regel unbekannt (nur ein Admin kann sie lesen)")
            case .noStatusCheck: return L("No status check required", "Keine Statusprüfung nötig")
            case .statusChecksUnknown: return L("Status checks unknown (only an admin can read them)", "Statusprüfungen unbekannt (nur ein Admin kann sie lesen)")
            case .forcePushAllowed: return L("Force pushes allowed", "Force-Push erlaubt")
            case .forcePushUnknown: return L("Force push rule unknown (only an admin can read it)", "Force-Push-Regel unbekannt (nur ein Admin kann sie lesen)")
            case .deletable: return L("The branch can be deleted", "Der Branch kann gelöscht werden")
            case .deletionUnknown: return L("Deletion rule unknown (only an admin can read it)", "Lösch-Regel unbekannt (nur ein Admin kann sie lesen)")
            }
        }
    }

    struct Verdict: Equatable {
        var state: State
        var protected: Bool
        var pullRequest: Bool?
        var statusChecks: Bool?
        var forcePushBlocked: Bool?
        var deletionBlocked: Bool?
        var notes: [Note]
    }

    static func verdict(_ f: Facts) -> Verdict {
        let rulePR = f.rules.contains("pull_request"), ruleChecks = f.rules.contains("required_status_checks")
        let prot = f.branchProtected || !f.rules.isEmpty
        let pr: Bool? = rulePR ? true : (f.classic.map(\.pullRequest) ?? (f.branchProtected ? nil : false))
        let checks: Bool? = (ruleChecks || f.branchChecks > 0) ? true : (f.classic.map(\.statusChecks) ?? (f.branchProtected ? nil : false))
        let force: Bool? = f.rules.contains("non_fast_forward") ? true : (f.branchProtected ? f.classic.map { !$0.forcePush } : false)
        let deletion: Bool? = f.rules.contains("deletion") ? true : (f.branchProtected ? f.classic.map { !$0.deletion } : false)
        let state: State = !prot ? .unprotected : (pr == true && checks == true ? .ok : .partial)
        var notes: [Note] = []
        if prot {
            if pr == false { notes.append(.noPullRequest) } else if pr == nil { notes.append(.pullRequestUnknown) }
            if checks == false { notes.append(.noStatusCheck) } else if checks == nil { notes.append(.statusChecksUnknown) }
            if force == false { notes.append(.forcePushAllowed) } else if force == nil { notes.append(.forcePushUnknown) }
            if deletion == false { notes.append(.deletable) } else if deletion == nil { notes.append(.deletionUnknown) }
        }
        return Verdict(state: state, protected: prot, pullRequest: pr, statusChecks: checks, forcePushBlocked: force, deletionBlocked: deletion, notes: notes)
    }

    /// The facts from the JSON row the CLI builds (bpr_repo), as in the shared fixture.
    static func facts(_ d: [String: Any]) -> Facts {
        func bool(_ v: Any?) -> Bool { (v as? NSNumber)?.boolValue ?? false }
        let c = d["classic"] as? [String: Any]
        return Facts(repo: d["repo"] as? String ?? "", defaultBranch: d["default"] as? String ?? "", isPrivate: bool(d["private"]),
                     branchProtected: bool(d["branchProtected"]), branchChecks: (d["branchChecks"] as? NSNumber)?.intValue ?? 0,
                     rules: d["rules"] as? [String] ?? [],
                     classic: c.map { .init(pullRequest: bool($0["pullRequest"]), statusChecks: bool($0["statusChecks"]),
                                            forcePush: bool($0["forcePush"]), deletion: bool($0["deletion"])) })
    }

    /// One line for the screen.
    static func summary(_ v: Verdict, repo: String, branch: String) -> String {
        switch v.state {
        case .unprotected: return L("\(repo) \(branch): not protected", "\(repo) \(branch): nicht geschützt")
        case .partial: return L("\(repo) \(branch): protected, \(v.notes.count) notes", "\(repo) \(branch): geschützt, \(v.notes.count) Hinweise")
        case .ok: return L("\(repo) \(branch): pull request and checks required", "\(repo) \(branch): Pull Request und Prüfungen nötig")
        }
    }
}
