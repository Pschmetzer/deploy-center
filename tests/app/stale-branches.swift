// Branches to clean up (StaleBranches.swift, `deploys stale-branches`): reading the report, the toast.
import Foundation

func suite_stale_branches() {
    let json = #"{"days":90,"repos":[{"repo":"acme/shop","projects":["vercel:shop"],"default":"main","branches":[],"merged":2,"stale":1}],"merged":2,"stale":1,"unreadable":[]}"#
    let r = StaleBranches.parse(Data(json.utf8))
    expect("stale branches: read", "\(r?.merged ?? 0) \(r?.stale ?? 0) \(r?.repos.count ?? 0)", "2 1 1")
    expect("stale branches: a broken answer is nil", StaleBranches.parse(Data("[]".utf8)) == nil, true)
    expect("stale branches: the toast", StaleBranches.line(r), L("2 merged and 1 stale branches in 1 repos – copied", "2 gemergte und 1 liegengebliebene Branches in 1 Repos – kopiert"))
    let none = StaleBranches.Report(days: 90, repos: [], merged: 0, stale: 0)
    expect("stale branches: nothing", StaleBranches.line(none), L("No branch to clean up – copied", "Kein Branch zum Aufräumen – kopiert"))
}
