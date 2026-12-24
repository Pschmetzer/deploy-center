// Branch protection (BranchProtection.swift, `deploys branch-protection`).
import Foundation

func suite_branch_protection() {
    let json = #"{"repos":[{"repo":"acme/api","projects":["render:api"],"default":"trunk","private":true,"protected":false,"pullRequest":false,"statusChecks":false,"forcePushBlocked":false,"deletionBlocked":false,"state":"unprotected","notes":[]},{"repo":"acme/docs","projects":[],"default":"main","private":false,"protected":true,"pullRequest":null,"statusChecks":true,"forcePushBlocked":null,"deletionBlocked":null,"state":"partial","notes":["pull request rule unknown (only an admin can read it)","force push rule unknown (only an admin can read it)"]},{"repo":"acme/shop","projects":[],"default":"main","private":false,"protected":true,"pullRequest":true,"statusChecks":true,"forcePushBlocked":true,"deletionBlocked":true,"state":"ok","notes":[]}],"unprotected":1,"partial":1,"unreadable":[]}"#
    let r = BranchProtectionReport.parse(Data(json.utf8))
    expect("branch protection: read", "\(r?.repos.count ?? 0) \(r?.unprotected ?? 0) \(r?.repos[1].pullRequest == nil)", "3 1 true")
    expect("branch protection: a broken answer is nil", BranchProtectionReport.parse(Data("[]".utf8)) == nil, true)
    expect("branch protection: the headline", r!.summary, L("1 default branch is unprotected.", "1 Standard-Branch ist ungeschützt."))
    expect("branch protection: unprotected line", BranchProtectionReport.line(r!.repos[0]), "trunk · " + L("unprotected", "ungeschützt"))
    expect("branch protection: unknown line", BranchProtectionReport.line(r!.repos[1]), "main · " + L("pull request rule unknown (admin only)", "Pull-Request-Regel unbekannt (nur für Admins)") + ", " + L("force push rule unknown (admin only)", "Force-Push-Regel unbekannt (nur für Admins)"))
    expect("branch protection: ok line", BranchProtectionReport.line(r!.repos[2]), "main · " + L("pull request and checks required", "Pull Request und Checks nötig"))
    expect("branch protection: the settings page", BranchProtectionReport.url("acme/api")?.absoluteString ?? "nil", "https://github.com/acme/api/settings/branches")
}
