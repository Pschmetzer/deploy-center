// Unreleased (Unreleased.swift, `deploys unreleased`): reading the report, the toast.
import Foundation

func suite_unreleased() {
    let json = #"{"min":1,"repos":[{"repo":"acme/shop","default":"main","release":{"tag":"v2.3.0","kind":"release","date":"2026-10-31T12:00:00Z"},"ahead":3,"commits":[],"projects":[],"releaseDays":29,"pullRequests":[41,44]},{"repo":"acme/new","default":"main","release":null,"ahead":null,"commits":[],"projects":[],"releaseDays":null,"pullRequests":[]}],"unreleased":1,"neverReleased":["acme/new"],"unreadable":[]}"#
    let r = Unreleased.parse(Data(json.utf8))
    expect("unreleased: read", "\(r?.unreleased ?? 0) \(r?.repos.count ?? 0) \(r?.repos.first?.release?.tag ?? "-")", "1 2 v2.3.0")
    expect("unreleased: a broken answer is nil", Unreleased.parse(Data("[]".utf8)) == nil, true)
    expect("unreleased: the toast names the repo", Unreleased.line(r).contains("v2.3.0"), true)
    let none = Unreleased.Report(repos: [], unreleased: 0)
    expect("unreleased: nothing", Unreleased.line(none), L("Every repo is at its last release – copied", "Jedes Repo steht auf seinem letzten Release – kopiert"))
}
