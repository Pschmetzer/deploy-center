// App tests: the Agents window (app/Agents.swift): reading mod agents, the CLI's agent list and a transcript.

import Foundation
import Security

@MainActor func suite_agents() {
    let ts = """
    await $.agent.register({
      name: 'recherche',
      description: 'Sucht Fakten.',
      prompt: 'Du recherchierst. Aendere nichts, auch nicht \\'x\\'.',
      tools: ['Read', 'WebSearch'],
      model: 'sonnet',
    })
    await $.agent.register({ name: 'ohne-prompt', description: 'fehlt' })
    """
    let a = AgentCatalog.modAgents(ts, mod: "team")
    expect("agents: only complete ones", a.map(\.name), ["team:recherche"])
    expect("agents: model", a.first?.model, "sonnet")
    let def = a.first?.inline.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: [String: Any]] }?["team:recherche"]
    expect("agents: tools in --agents", def?["tools"] as? [String], ["Read", "WebSearch"])
    expect("agents: escaped quote", def?["prompt"] as? String, "Du recherchierst. Aendere nichts, auch nicht 'x'.")
    expect("agents: cli list", AgentCatalog.cliNames("--agent 'x' not found. Available agents: claude, Explore, deploy-center:ship-reviewer\n"),
           ["claude", "Explore", "deploy-center:ship-reviewer"])

    let f = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).jsonl")
    let lines = [
        #"{"type":"user","message":{"role":"user","content":"Bau X"}}"#,
        #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}"#,
        #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#,
        #"{"type":"user","isMeta":true,"message":{"content":"meta"}}"#,
        #"{"type":"assistant","message":{"content":[{"type":"text","text":"Fertig."}]}}"#,
    ]
    try? lines.joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: f) }
    expect("agents: transcript chat", Transcript.messages(f).map { "\($0.role):\($0.text)" }, ["user:Bau X", "agent:Fertig."])

    let links = ChatList.shown("[harmless](file:///tmp/x) [app](myapp://run) [docs](https://example.com/x)", demo: false)
    expect("agents: only web links in a chat", links.runs.compactMap { $0.link?.scheme }, ["https"])
    expect("agents: demo mode hides chat texts", String(ChatList.shown("acme-shop in ~/acme", demo: true).characters).contains("acme"), false)
}

/// The screen sharing identity (app/RemoteScreen.swift) lives for one session: nothing of it may reach the keychain.
@MainActor func suite_screen_identity() {
    expect("screen identity: stays in memory", RemoteScreen.importOptions("x")[kSecImportToMemoryOnly as String] as? Bool, true)
}
