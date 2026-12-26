// The chat of Deploy Center (app/DeployChat.swift): which account answers, what it may run, what moves along.
import AppKit

func suite_deploy_chat() {
    typealias C = DeployChat
    func acc(_ n: String, _ week: Double?, ready: Bool = true) -> StarterAccount {
        .init(name: n, email: nil, week: week, resetsAt: nil, ready: ready, allowed: true, coolUntil: nil, out: 0)
    }
    let all = [acc("a", 0.9), acc("b", 0.1), acc("full", 1, ready: false)]
    expect("chat: the account with the most quota first", C.order(all, current: nil), ["b", "a"])
    expect("chat: it stays on its account while there is room", C.order(all, current: "a"), ["a", "b"])
    expect("chat: a full account is left", C.order(all, current: "full"), ["b", "a"])
    expect("quota: all accounts together, one without a number left out", HubQuota.free([acc("a", 0.4), acc("b", 1.2), acc("c", nil)]).map { Int(($0 * 100).rounded()) }, 30)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), pic = dir.appendingPathComponent("a b.png").path
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let png = rep.representation(using: .png, properties: [:])!
    try? png.write(to: URL(fileURLWithPath: pic))
    let parts = ChatImages.split(pic + "\nWhat is this?\n" + pic)
    expect("chat: pictures at the top are apart from the text", parts.paths + [parts.text], [pic, "What is this?\n" + pic])
    expect("chat: a picture that is gone stays a path", ChatImages.split("/no/such.png\nx").text, "/no/such.png\nx")
    expect("chat: pictures and text join again", ChatImages.join([pic], "x"), pic + "\nx")
    let sent = (try? JSONSerialization.jsonObject(with: ChatImages.message([pic, "/no/such.png"], text: "hi"))) as? [String: Any]
    let sentBlocks = (sent?["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    expect("chat: the picture goes along, one that cannot be read is named", sentBlocks.map { $0["type"] as? String ?? "" } + [sentBlocks.last?["text"] as? String ?? ""],
           ["image", "text", "hi\n(This picture could not be read: /no/such.png)"])
    expect("chat: with pictures the message comes over the standard input", C.arguments(session: "s1", rules: "r").contains("--input-format"), true)
    let board = NSPasteboard(name: .init("dc-test-" + UUID().uuidString)); defer { board.releaseGlobally() }
    board.clearContents(); board.setString("x", forType: .string); board.setData(png, forType: .png)
    expect("chat: copied text is pasted as text, also with a picture of it", ChatImages.pasted(board).count, 0)
    board.clearContents(); board.writeObjects([URL(fileURLWithPath: pic) as NSURL])
    expect("chat: a copied file is added", ChatImages.pasted(board).map(\.path), [pic])
    expect("chat: the chosen model", C.arguments(session: nil, model: "opus", rules: "r").contains("opus") && C.rules(repos: [], own: "", model: "opus").contains("--model opus"), true)
    expect("chat: an unknown saved model is sonnet", [C.model("gpt"), C.model(nil), C.model("haiku")], ["sonnet", "sonnet", "haiku"])
    expect("cloud: markers and comments are not shown", CloudReport.readable("Fixed [dc-task:0123456789]\n<!-- x -->\n- one"), "Fixed\n\n- one")
    expect("chat: goes on with its session", Array(C.arguments(session: "s1", rules: "r").suffix(2)), ["--resume", "s1"])
    expect("chat: nothing that deploys or merges is allowed", C.allowed.contains { $0.contains("deploy:") || $0.contains("merge") || $0.contains("rollback") || $0 == "Bash" }, false)
    // What the CLI prints while it answers, cut in the middle of a line as a pipe does it.
    // What it may do: reading goes through, everything else is a question.
    let rights = (try? JSONSerialization.jsonObject(with: Data(ChatRights.settings(C.allowed + ["Bash(npm view x)"]).utf8))) as? [String: [String: [String]]] ?? [:]
    let may = rights["permissions"] ?? [:]
    expect("chat: reading commands and what was allowed for good run by themselves", ["Bash(deploys status:*)", "Bash(gh pr view:*)", "Bash(npm view x)"].allSatisfy { may["allow"]?.contains($0) == true }, true)
    expect("chat: going live is asked and keys are refused", may["ask"]?.contains("Bash(deploys deploy:*)") == true && may["deny"]?.contains("Read(//**/.env)") == true, true)
    let modes = C.arguments(session: nil, rules: "r")
    expect("chat: unknown commands are asked, never skipped", modes[modes.firstIndex(of: "--permission-mode")! + 1], "manual")
    let spoken = C.arguments(session: nil, rules: "r", spoken: true)
    expect("chat: spoken to, nothing waits for a card nobody sees", spoken[spoken.firstIndex(of: "--permission-mode")! + 1], "dontAsk")
    for c in ["deploys deploy shop --yes", "deploys rollback shop", "git push --force", "rm -rf x", "gh pr merge 3", "gh api -X DELETE x", "bash -c 'x'", "ls *", "ls\nls", "/bin/rm x"] {
        expect("chat: asked every time: " + c, ChatAsk.rule(command: c) == nil, true)
    }
    expect("chat: always allow remembers this very command", ChatAsk.rule(command: "deploys logins list"), "Bash(deploys logins list)")
    let project = dir.appendingPathComponent("shop"), code = project.appendingPathComponent("src/a.swift").path
    try? FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
    expect("chat: always allow for a file means its project", ChatAsk.rule(path: code), "Read(/\(project.standardizedFileURL.path)/**)")
    expect("chat: outside a project it is asked every time", ChatAsk.rule(path: dir.path) == nil, true)
    expect("chat: the home folder is no project", ChatAsk.rule(path: code, home: project) == nil, true)
    let asking = ChatStream()
    func question(_ id: String, _ command: String) -> Data {
        Data("{\"type\":\"control_request\",\"request_id\":\"\(id)\",\"request\":{\"subtype\":\"can_use_tool\",\"tool_name\":\"Bash\",\"input\":{\"command\":\"\(command)\"}}}\n".utf8)
    }
    asking.feed(question("q1", "npm view x") + question("q2", "touch a"))
    expect("chat: the exact commands wait for the person", asking.asks.map(\.what), ["npm view x", "touch a"])
    func answered(_ r: ChatAsk.Reply) -> [String: Any] {
        let o = (try? JSONSerialization.jsonObject(with: asking.asks[0].answer(r))) as? [String: Any]
        return (o?["response"] as? [String: Any])?["response"] as? [String: Any] ?? [:]
    }
    expect("chat: declining allows nothing", [answered(.no)["behavior"] as? String, answered(.no)["updatedInput"] as? String], ["deny", nil])
    expect("chat: allowing gives the same command back", (answered(.once)["updatedInput"] as? [String: String])?["command"], "npm view x")
    expect("chat: only always allow changes the rules", [answered(.once)["updatedPermissions"] == nil, answered(.always)["updatedPermissions"] == nil], [true, false])
    expect("chat: a question is answered once", [asking.take("q1"), asking.take("q1")], [true, false])
    asking.feed(Data("{\"type\":\"control_cancel_request\",\"request_id\":\"q2\"}\n".utf8))
    expect("chat: a question the CLI takes back is gone", asking.asks.isEmpty, true)

    let stream = ChatStream()
    let printed = Data([#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text","text":""}}}"#,
                        #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Grü"}}}"#,
                        #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"ße"}}}"#,
                        #"{"type":"assistant","message":{"content":[{"type":"text","text":"Grüße"},{"type":"tool_use","input":{"command":"gh pr list"}}]}}"#, ""].joined(separator: "\n").utf8)
    for byte in printed { stream.feed(Data([byte])) }
    expect("chat: the answer shows word by word, each text once", stream.now.texts, ["Grüße"])
    expect("chat: it says what it is doing", stream.now.step, ChatStream.step("gh pr list"))
    let end = C.answer(printed + Data(#"{"type":"result","result":"done","is_error":false,"session_id":"s9"}"#.utf8))
    expect("chat: the last line is the answer", [end.text, end.session ?? ""], ["done", "s9"])
    let blocks: [ChatBlock] = [.heading(1, "T"), .text("hi\nyou"), .list([.init(indent: 0, marker: "1.", text: "a\nmore"), .init(indent: 1, marker: "•", text: "b")]),
                               .quote("q"), .table([["x", "y"], ["1", "2"]]), .code("sh", "# no title\n\nls")]
    expect("chat: Markdown in blocks", ChatBlock.parse("# T\nhi\nyou\n\n1. a\n   more\n  - b\n> q\n| x | y |\n|---|---|\n| 1 | 2 |\n```sh\n# no title\n\nls") == blocks, true)
    let m = [AgentMessage(role: "user", text: "old", at: Date()), AgentMessage(role: "agent", text: "⚠︎ failed", at: Date()), AgentMessage(role: "agent", text: "started", at: Date())]
    let h = C.handover(m, text: "new one")
    expect("chat: the next account gets the conversation, no errors", h.contains("Person: old") && h.contains("You: started") && !h.contains("failed") && h.hasSuffix("new one"), true)
    expect("chat: the first message goes out as it is", C.handover([], text: "hi"), "hi")
    let full = C.answer(Data(#"{"result":"You've hit your weekly limit · resets Dec 29","is_error":true,"session_id":"x"}"#.utf8))
    expect("chat: a full account hands on", full.next, true)
    let ok = C.answer(Data(#"{"result":"Your weekly limit reached 5 %","is_error":false,"session_id":"x"}"#.utf8))
    expect("chat: an answer about limits is an answer", ok.next || ok.failed, false)
    let h1 = #"{"sessions":[{"repo":"acme/shop","session":"https://claude.ai/code/cse_01Ab","account":"u1","at":5,"tasks":3,"out":true},{"repo":"acme/x","session":"https://evil.example/code/session_1","account":null,"at":6,"tasks":1,"out":false}]}"#
    let l = (try? JSONDecoder().decode(HubText.Handed.self, from: Data(h1.utf8))).map(HubText.handed) ?? []
    expect("hub: a handed out session opens under its page, others than claude.ai are left out", l.map(\.id), ["session_01Ab"])
    expect("hub: it knows its account and works", l.first?.account == "u1" && l.first?.status == .working, true)
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("deploy-chat-\(UUID().uuidString).jsonl")
    let big = #"{"type":"user","message":{"content":[{"type":"tool_result","content":""# + String(repeating: "x", count: 1_500_000) + #""}]}}"#
    try? [#"{"type":"assistant","message":{"content":[{"type":"text","text":"before"}]}}"#, big, #"{"type":"assistant","message":{"content":[{"type":"text","text":"after"}]}}"#]
        .joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
    expect("transcript: a long tool output hides no message before it", Transcript.messages(f).map(\.text), ["before", "after"])
    try? FileManager.default.removeItem(at: f)
    var shelf = HubShelf()
    let work = shelf.addFolder(" Work ")!, url = URL(string: "https://claude.ai/code/session_01Abc")!
    expect("folders: a taken name is the same folder", shelf.addFolder("work") == work && shelf.addFolder("  ") == nil && shelf.folders.count == 1, true)
    shelf.change("s1", saved: .init(name: "shop", account: "a", url: url, started: 1)) { $0.folder = work }
    expect("folders: a session is in its folder", shelf.place("s1") == .folder(work), true)
    expect("folders: a kept cloud session stays when the cloud list drops it", shelf.missing(from: []).map(\.name) + shelf.missing(from: ["s1"]).map(\.name), ["shop"])
    shelf.change("s1") { $0.pinned = true }
    expect("folders: pinned shows on top only", shelf.place("s1") == .pinned, true)
    shelf.change("s1") { $0.archived = true }
    expect("folders: archived, but never one that asks", shelf.place("s1") == .archive && shelf.place("s1", asks: true) == .pinned, true)
    shelf.change("s1") { $0.archived = false; $0.pinned = false }
    shelf.rename("s1", " New name ")
    expect("folders: renamed", shelf.marks["s1"]?.name, "New name")
    expect("folders: survives saving", (try? JSONDecoder().decode(HubShelf.self, from: JSONEncoder().encode(shelf))) == shelf, true)
    shelf.removeFolder(work)
    expect("folders: removing one keeps its content", shelf.place("s1") == .list && shelf.folders.isEmpty, true)
    shelf.rename("s1", "")
    expect("folders: nothing left to remember", shelf.marks.isEmpty, true)
}
