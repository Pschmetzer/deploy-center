// GitHub Actions secrets (ActionsSecrets.swift, `deploys actions-secrets`): reading the report, the lines, the link.
import Foundation

func suite_actions_secrets() {
    let json = #"{"days":365,"repos":[{"repo":"acme/shop","projects":["vercel:shop"],"total":3,"old":2,"secrets":[{"name":"VERCEL_TOKEN","updatedAt":"2024-06-01T00:00:00Z","days":912},{"name":"NPM_TOKEN","updatedAt":"2025-11-01T00:00:00Z","days":394}]}],"old":2,"unreadable":[]}"#
    let r = ActionsSecretsReport.parse(Data(json.utf8))
    expect("actions secrets: read", "\(r?.old ?? 0) \(r?.repos.first?.secrets.count ?? 0)", "2 2")
    expect("actions secrets: a broken answer is nil", ActionsSecretsReport.parse(Data("[]".utf8)) == nil, true)
    expect("actions secrets: a line", ActionsSecretsReport.line(r!.repos[0].secrets[0]), L("VERCEL_TOKEN · 912 days", "VERCEL_TOKEN · 912 Tage"))
    expect("actions secrets: the link", ActionsSecretsReport.url("acme/shop")?.absoluteString ?? "", "https://github.com/acme/shop/settings/secrets/actions")
    expect("actions secrets: the headline", r!.summary, L("2 Actions secrets unchanged for 365 days or more.", "2 Actions-Secrets sind seit 365 Tagen oder länger unverändert."))
    let closed = ActionsSecretsReport.parse(Data(#"{"days":365,"repos":[],"old":0,"unreadable":["acme/api"]}"#.utf8))
    expect("actions secrets: no all-clear for unread repos", closed?.summary,
           L("No old Actions secret found, but not every repo could be read (not readable: 1).", "Kein altes Actions-Secret gefunden, aber nicht alle Repos waren lesbar (nicht lesbar: 1)."))
    // Branch protection (BranchProtection.swift) says the same about repos it could not read.
    let branches = BranchProtectionReport.parse(Data(#"{"repos":[],"unprotected":0,"partial":0,"unreadable":["acme/api","acme/web"]}"#.utf8))
    expect("branch protection: no all-clear for unread repos", branches?.summary, L("Repos checked: 0, not readable: 2.", "Repos geprüft: 0, nicht lesbar: 2."))
}
