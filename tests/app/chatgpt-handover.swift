// The hand over from ChatGPT to Claude (ChatGPTHandover.swift): the transcript, what goes into the prompt, the file.
import Foundation

func suite_chatgpt_handover() {
    let talk = [ChatGPTMessage(role: "user", text: " Build a parser "), ChatGPTMessage(role: "assistant", text: "Done."),
                ChatGPTMessage(role: "user", text: "   ")]
    let clean = ChatGPTHandover.cleaned(talk)
    expect("chatgpt: empty messages are left out", "\(clean.count) \(clean.first?.text ?? "")", "2 Build a parser")
    let long = [ChatGPTMessage(role: "user", text: String(repeating: "a", count: 90)), ChatGPTMessage(role: "assistant", text: "end")]
    expect("chatgpt: the tail keeps whole messages", ChatGPTHandover.tail(long, limit: 50), "## ChatGPT\n\nend")
    expect("chatgpt: one huge message is cut from its start", ChatGPTHandover.tail([long[0]], limit: 10), "…aaaaaaaaaa")

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-chatgpt-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let prompt = try? ChatGPTHandover.prepare(title: "Parser", source: "src", folder: "/x/y", messages: talk, into: dir)
    let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    let path = dir.appendingPathComponent(files.first ?? "-").path
    expect("chatgpt: one file is written", files.count, 1)
    expect("chatgpt: only this user reads it", (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int ?? 0, 0o600)
    expect("chatgpt: the file holds the conversation", (try? String(contentsOfFile: path, encoding: .utf8))?.contains("Build a parser") ?? false, true)
    expect("chatgpt: the prompt names file and folder", (prompt?.contains(path) ?? false) && (prompt?.contains("/x/y") ?? false), true)

    let user = #"{"type":"userMessage","id":"1","content":[{"type":"text","text":"Hi"},{"type":"image"}]}"#
    expect("chatgpt: a Codex user message", CodexThreads.message(user)?.text ?? "", "Hi")
    expect("chatgpt: a Codex answer", CodexThreads.message(#"{"type":"agentMessage","text":"Yes"}"#)?.role ?? "", "assistant")
    expect("chatgpt: tool calls are left out", CodexThreads.message(#"{"type":"commandExecution"}"#) == nil, true)
    expect("chatgpt: the title is one line without marks", CodexThreads.shortTitle("## Fix the build\nmore"), "Fix the build")
    for n in ["state_4.sqlite", "state_5.sqlite", "state_5.sqlite-wal"] { try? Data().write(to: dir.appendingPathComponent(n)) }
    expect("chatgpt: the newest database", CodexThreads.database("state", in: dir)?.lastPathComponent ?? "", "state_5.sqlite")

    let page = ChatGPTBrowser.Page(title: "T", url: nil, messages: [.init(role: "user", text: "q")], selection: "short")
    expect("chatgpt: a small selection does not replace the chat", ChatGPTBrowser.messages(page) == [ChatGPTMessage(role: "user", text: "q")], true)
    expect("chatgpt: only ChatGPT and sign-in pages stay in the window",
           ChatGPTNav.allowed(URL(string: "https://auth.openai.com/x")) && !ChatGPTNav.allowed(URL(string: "https://evilchatgpt.com/")), true)
}
