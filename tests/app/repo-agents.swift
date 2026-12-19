// Agents (RepoAgents.swift, `deploys agents`).
import Foundation

func suite_repo_agents() {
    let repos = #"[{"repo":"acme/shop","path":"/x","branch":"main","agents":[{"name":"prepush-coach","model":"haiku","tools":"Bash(git:*)","state":"changed"},{"name":"mine","model":"sonnet","tools":null,"state":"own"}],"missing":["build-learner"]}]"#
    let tpls = #"[{"name":"build-learner","source":"shipped","model":"haiku","description":"x"},{"name":"prepush-coach","source":"shipped","model":"haiku","description":"y"}]"#
    let r = RepoAgentsReport.parse(Data(repos.utf8), Data(tpls.utf8))
    expect("agents: read", "\(r?.repos.count ?? 0) \(r?.templates.count ?? 0)", "1 2")
    expect("agents: a broken answer is nil", RepoAgentsReport.parse(Data("{}".utf8), Data(tpls.utf8)) == nil, true)
    expect("agents: headline", r!.summary, L("1 repos, 2 agents, 1 differ from their template.", "1 Repos, 2 Agenten, 1 weichen von der Vorlage ab."))
    expect("agents: actions", r!.actions(r!.repos[0]).map { "\($0.verb) \($0.name)" }.joined(separator: ","), "install build-learner,update prepush-coach")
    expect("agents: repos to match", r!.toMatch, 1)
    let sug = #"[{"repo":"acme/shop","suggest":[{"name":"copy-check","why":"translation files"}]}]"#
    let rs = RepoAgentsReport.parse(Data(repos.utf8), Data((tpls.dropLast() + #",{"name":"copy-check","source":"shipped","model":"haiku","description":"z"}]"#).utf8), Data(sug.utf8))
    expect("agents: suggestion first", rs!.actions(rs!.repos[0]).first.map { "\($0.verb) \($0.name)" }, "install copy-check")
    expect("agents: line", RepoAgentsReport.line(r!.repos[0].agents[1]), "mine (sonnet, " + L("own", "eigener") + ")")
    expect("agents: PR links", RepoAgentsReport.prLinks("acme/shop: https://github.com/acme/shop/pull/7\nacme/web: already").map(\.absoluteString), ["https://github.com/acme/shop/pull/7"])
}
