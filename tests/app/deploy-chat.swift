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
    let args = C.arguments(text: "--help", session: "s1", rules: "r")
    expect("chat: a message that starts with a dash is no option", Array(args.suffix(2)), ["--", "--help"])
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
    expect("chat: with pictures the message comes over the standard input", Array(C.arguments(text: nil, session: "s1", rules: "r").suffix(2)), ["--input-format", "stream-json"])
    let board = NSPasteboard(name: .init("dc-test-" + UUID().uuidString)); defer { board.releaseGlobally() }
    board.clearContents(); board.setString("x", forType: .string); board.setData(png, forType: .png)
    expect("chat: copied text is pasted as text, also with a picture of it", ChatImages.pasted(board).count, 0)
    board.clearContents(); board.writeObjects([URL(fileURLWithPath: pic) as NSURL])
    expect("chat: a copied file is added", ChatImages.pasted(board).map(\.path), [pic])
    expect("chat: the chosen model", C.arguments(text: "a", session: nil, model: "opus", rules: "r").contains("opus") && C.rules(repos: [], own: "", model: "opus").contains("--model opus"), true)
    expect("chat: an unknown saved model is sonnet", [C.model("gpt"), C.model(nil), C.model("haiku")], ["sonnet", "sonnet", "haiku"])
    expect("cloud: markers and comments are not shown", CloudReport.readable("Fixed [dc-task:0123456789]\n<!-- x -->\n- one"), "Fixed\n\n- one")
    expect("chat: goes on with its session", args.firstIndex(of: "--resume").map { args[$0 + 1] }, "s1")
    expect("chat: nothing that deploys or merges is allowed", C.allowed.contains { $0.contains("deploy:") || $0.contains("merge") || $0.contains("rollback") || $0 == "Bash" }, false)
    // What the CLI prints while it answers, cut in the middle of a line as a pipe does it.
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

    // Delete can be undone until the app quits: the chat comes back where it was, with its place in the sidebar.
    let three = ["one", "two", "three"].map { DeployChatThread(title: $0) }
    var left = three, bin = ChatTrash()
    bin.take(three[1].id, from: &left, mark: HubShelf.Mark(pinned: true))
    bin.take(three[2].id, from: &left, mark: nil)
    expect("chat delete: gone from the list", left.map(\.title), ["one"])
    expect("chat delete: the last one comes back first", bin.putBack(into: &left)?.thread.title ?? "nil", "three")
    let second = bin.putBack(into: &left)
    expect("chat delete: back where it was", left.map(\.title), ["one", "two", "three"])
    expect("chat delete: with its pin", second?.mark?.pinned == true, true)
    expect("chat delete: nothing left to undo", bin.putBack(into: &left) == nil, true)
}
