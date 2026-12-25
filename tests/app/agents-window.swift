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
    let brackets = """
    await $.agent.register({
      name: 'pruefer', // the mod's own (strict) one
      description: 'Prueft (streng).',
      /* isn't ) the end */
      prompt: 'Lies alles (auch Tests) }) und berichte.',
      schema: z.object({ tief: 1 }),
      tools: ['Read'],
      model: 'haiku',
    })
    """
    let b = AgentCatalog.modAgents(brackets, mod: "team").first
    let bdef = b?.inline.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: [String: Any]] }?["team:pruefer"]
    expect("agents: brackets in the text", bdef?["prompt"] as? String, "Lies alles (auch Tests) }) und berichte.")
    expect("agents: brackets keep the tool limit", bdef?["tools"] as? [String], ["Read"])
    expect("agents: brackets keep the model", b?.model, "haiku")
    expect("agents: cli list", AgentCatalog.cliNames("--agent 'x' not found. Available agents: claude, Explore, deploy-center:ship-reviewer\n"),
           ["claude", "Explore", "deploy-center:ship-reviewer"])

    // Stopping an agent ends its process long before the time limit.
    let run = Tool.Running()
    run.cancel()
    let stopped = waitFor { await Tool.exec("/bin/sleep", ["30"], timeout: 10, running: run).status }
    expect("agents: a stopped run ends at once", stopped != nil && stopped != 0, true)

    let store = SessionControlStore()
    store.window("sessions", open: true); store.window("agents", open: true); store.window("agents", open: false)
    expect("agents: closing one window leaves the other open", store.windowOpen, true)
    store.window("sessions", open: false)
    expect("agents: no window left", store.windowOpen, false)

    let f = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).jsonl")
    let lines = [
        #"{"type":"user","message":{"role":"user","content":"Bau X"}}"#,
        #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}"#,
        #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#,
        #"{"type":"user","isMeta":true,"message":{"content":"meta"}}"#,
        #"{"type":"assistant","timestamp":"2026-01-02T03:04:05.678Z","message":{"content":[{"type":"text","text":"Fertig."}]}}"#,
    ]
    try? lines.joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: f) }
    expect("agents: transcript chat", Transcript.messages(f).map { "\($0.role):\($0.text)" }, ["user:Bau X", "agent:Fertig."])
    expect("agents: a second read is the same", Transcript.messages(f), Transcript.messages(f))
    expect("agents: the line's own time", Transcript.messages(f).last.map { Int($0.at.timeIntervalSince1970) }, 1_767_323_045)

    let links = ChatList.shown("[harmless](file:///tmp/x) [app](myapp://run) [docs](https://example.com/x)", demo: false)
    expect("agents: only web links in a chat", links.runs.compactMap { $0.link?.scheme }, ["https"])
    expect("agents: demo mode hides chat texts", String(ChatList.shown("acme-shop in ~/acme", demo: true).characters).contains("acme"), false)

    // Messages sent with `control send`: the transcript does not hold them.
    let inbox = ChatMail.inbox(Data("{\"at\":300,\"kind\":\"note\",\"text\":\"later\"}\nbroken\n".utf8))
    expect("agents: waiting messages from the inbox", inbox, [ChatMail.Entry(at: 300, text: "later")])
    let handed = ChatMail.delivered(Data("50\tStop\told\n60\tStop\tgo on: the turn ended after announcing its next step\n150\tPostToolUse\tread this\n".utf8))
    expect("agents: handed over from the log", handed.map(\.text), ["old", "read this"])
    let at = { (t: Double) in Date(timeIntervalSince1970: t) }
    let chat = [AgentMessage(role: "user", text: "Build X", at: at(100)), AgentMessage(role: "agent", text: "Done.", at: at(200))]
    // "never mind" left the inbox at 260: the hand-over at 270 was another message's, so it stays withdrawn.
    let left = [ChatMail.Entry(at: 120, text: "read this"): 160.0, ChatMail.Entry(at: 250, text: "never mind"): 260.0]
    let later = handed + [ChatMail.Entry(at: 270, text: "next one")]
    let merged = ChatMail.merged(chat, box: ChatMail.Box(waiting: inbox, delivered: later), left: left)
    expect("agents: sent messages sit in the chat by time", merged.map { "\($0.text):\($0.mail?.rawValue ?? "-")" },
           ["Build X:-", "read this:delivered", "Done.:-", "never mind:withdrawn", "next one:delivered", "later:waiting"])

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-chats-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("agent-chats.json")
    try? Data("{not json".utf8).write(to: file)
    let read = AgentsStore.load(file)
    let kept = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    expect("agents: unreadable chats are moved aside, not written over",
           [read.writable, read.threads.isEmpty, !FileManager.default.fileExists(atPath: file.path), kept.contains { $0.contains("unreadable") }], [true, true, true, true])
    expect("agents: no file yet is no problem", AgentsStore.load(file).writable, true)
}

/// The screen sharing identity (app/RemoteScreen.swift) lives for one session: nothing of it may reach the keychain.
@MainActor func suite_screen_identity() {
    expect("screen identity: stays in memory", RemoteScreen.importOptions("x")[kSecImportToMemoryOnly as String] as? Bool, true)
}
