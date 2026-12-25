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
    let runs = AgentRuns.parse(Data(#"{"days":7,"count":2,"usd":0.4231,"byAgent":[{"agent":"prepush-coach","runs":2,"usd":0.4231}],"runs":[{"at":"2026-12-19T13:00:00Z","repo":"acme/shop","agent":"prepush-coach","model":"claude-haiku-5-5","in":1,"write":0,"hit":0,"out":1,"usd":0.16,"result":"ok"}]}"#.utf8))
    expect("agent runs: summary", runs?.summary ?? "", L("2 runs in 7 days, about $0.42 at API prices.", "2 Läufe in 7 Tagen, etwa 0,42\u{a0}$ zu API-Preisen."))
    expect("agent runs: line", runs.map { AgentRuns.line($0.runs[0]) } ?? "", "12-19 13:00 · acme/shop · prepush-coach · " + L("$0.16", "0,16\u{a0}$"))
    expect("claude today: money as the language writes it", ClaudeUsageDay(total: .init(tokens: 1_200_000, usd: 3.4)).line,
           L("Claude today: 1.2M tokens · about $3.40", "Claude heute: 1.2M Tokens · etwa 3,40\u{a0}$"))
    expect("agents: line", RepoAgentsReport.line(r!.repos[0].agents[1]), "mine (sonnet, " + L("own", "eigener") + ")")
    expect("agents: PR links", RepoAgentsReport.prLinks("acme/shop: https://github.com/acme/shop/pull/7\nacme/web: already").map(\.absoluteString), ["https://github.com/acme/shop/pull/7"])
    expect("agents: a failed run says why", RepoAgentsReport.resultText("", error: "gh is not signed in"),
           L("No pull request was opened: ", "Kein Pull Request geöffnet: ") + "gh is not signed in")
    let half = "acme/shop: https://github.com/acme/shop/pull/7\nacme/web: could not make a worktree"
    expect("agents: one repo failed, the rest is named", RepoAgentsReport.resultText(half + "\n", error: "Exit code 1"),
           L("Pull request opened, but not everything worked:", "Pull Request geöffnet, aber nicht alles hat geklappt:") + "\n" + half)
    let ask = RepoAgentsReport.question("acme/shop", "update", "prepush-coach", demo: true)
    expect("agents: demo mode asks with a stand-in", ask.contains("acme/shop") || !ask.contains(Demo.standIn("acme/shop")), false)
    expect("agents: the verb is translated", RepoAgentsReport.question("acme/shop", "install", "x", demo: false),
           L("Open a pull request in acme/shop that adds x?", "Pull Request in acme/shop öffnen, der x hinzufügt?"))
}
