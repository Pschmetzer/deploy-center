// The hand over from ChatGPT to Claude (ChatGPTHandover.swift): the transcript, what goes into the prompt, the file.
import Foundation

func suite_chatgpt_handover() {
    let talk = [ChatGPTMessage(role: "user", text: " Build a parser "), ChatGPTMessage(role: "assistant", text: "Done."),
                ChatGPTMessage(role: "user", text: "   ")]
    let clean = ChatGPTHandover.cleaned(talk)
    expect("chatgpt: empty messages are left out", "\(clean.count) \(clean.first?.text ?? "")", "2 Build a parser")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-chatgpt-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let brief = try? ChatGPTHandover.prepare(title: "Parser", source: "src", messages: talk, into: dir)
    let path = brief?.path ?? "-"
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    expect("chatgpt: only this user reads it", (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int ?? 0, 0o600)
    expect("chatgpt: goal first, the conversation as the appendix",
           (text.range(of: "## " + L("Goal", "Ziel"))?.lowerBound ?? text.endIndex) < (text.range(of: "Build a parser")?.lowerBound ?? text.startIndex), true)
    expect("chatgpt: the prompt names the file", ChatGPTHandover.prompt(file: path).contains(path), true)
    let script = ChatGPTHandover.script(folder: "/x/o'neil $(x)", claude: "/bin/claude", promptFile: "/p", briefDir: "/b")
    expect("chatgpt: the folder is one shell word", script.contains(#"cd '/x/o'\''neil $(x)' || exit 1"#), true)
    expect("chatgpt: no permission mode is passed", script.contains("permission"), false)

    let user = #"{"type":"userMessage","id":"1","content":[{"type":"text","text":"Hi"},{"type":"image"}]}"#
    expect("chatgpt: a Codex user message", CodexThreads.message(user)?.text ?? "", "Hi")
    expect("chatgpt: a Codex answer", CodexThreads.message(#"{"type":"agentMessage","text":"Yes"}"#)?.role ?? "", "assistant")
    expect("chatgpt: tool calls are left out", CodexThreads.message(#"{"type":"commandExecution"}"#) == nil, true)
    expect("chatgpt: the title is one line without marks", CodexThreads.shortTitle("## Fix the build\nmore"), "Fix the build")
    for n in ["state_4.sqlite", "state_5.sqlite", "state_5.sqlite-wal"] { try? Data().write(to: dir.appendingPathComponent(n)) }
    expect("chatgpt: the newest database", CodexThreads.database("state", in: dir)?.lastPathComponent ?? "", "state_5.sqlite")

    // The script for real, with a stand-in for claude that writes down what it got.
    let fake = try! ChatGPTHandover.write("#!/bin/sh\nprintf '[%s]\\n' \"$@\" > \(ChatGPTHandover.quoted(dir.appendingPathComponent("got").path))\n", name: "fake", into: dir, mode: 0o700)
    let p = try! ChatGPTHandover.write("Build it's $HOME `now`", name: "p", into: dir)
    let run = try! ChatGPTHandover.write(ChatGPTHandover.script(folder: dir.path, claude: fake.path, promptFile: p.path, briefDir: "/b c"), name: "run", into: dir, mode: 0o700)
    let zsh = Process()
    zsh.executableURL = run
    try? zsh.run(); zsh.waitUntilExit()
    expect("chatgpt: claude gets the prompt as one word, then the folder of the brief",
           (try? String(contentsOf: dir.appendingPathComponent("got"), encoding: .utf8)) ?? "", "[Build it's $HOME `now`]\n[--add-dir=/b c]\n")

    let db = dir.appendingPathComponent("state_9.sqlite")
    let make = Process()
    make.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    make.arguments = [db.path, "pragma journal_mode=wal; create table threads(id text, name text, title text, cwd text, updated_at int, archived int); insert into threads values('a-1', '', 'Parser', '/x', 1, 0);"]
    make.standardOutput = FileHandle.nullDevice
    try? make.run(); make.waitUntilExit()
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var found: [CodexThreads.Entry] = []
    Task.detached { found = await CodexThreads.list(in: dir); done.signal() }
    done.wait()
    expect("chatgpt: a database Codex has closed is read", found.first?.title ?? "", "Parser")

    let page = AppBrowser.Page(title: "T", url: nil, messages: [.init(role: "user", text: "q")], selection: "short")
    expect("chatgpt: a small selection is all that is handed over", AppBrowser.messages(page) == [ChatGPTMessage(role: "assistant", text: "short")], true)
    expect("browser: an address", AppBrowser.address("claude.ai/code")?.absoluteString ?? "", "https://claude.ai/code")
    expect("browser: words are a search", AppBrowser.address("swift web view")?.host ?? "", "duckduckgo.com")
    expect("browser: a look-alike host is not Claude", AppBrowser.isClaude(URL(string: "https://evilclaude.ai/")), false)
    expect("browser: pages do not start apps", BrowserNav.allowed(URL(string: "claude://x")), false)
}
