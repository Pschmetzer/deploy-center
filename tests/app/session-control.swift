// The session control panel (app/SessionControl.swift): the answer of `deploys control list --json` decodes, live
// sessions list stuck ones first, and a session is announced once per session and reason.
import AppKit

func suite_session_control() {
    let json = """
    [{"session":"aaaa1111","cwd":"/w/shop","pid":1,"state":"working","lastAt":1,"lastEvent":"PreToolUse","lastTool":"Bash","startedAt":1,"tools":3,
      "bash":{"command":"npm test","since":1},"alive":true,"calls":[{"pid":9,"ageS":300,"procs":2,"command":"npm test"}],"idleS":0,"bashS":300,"pending":true,"reason":"Bash runs 5 min","stuck":true},
     {"session":"bbbb2222","cwd":"/w/blog","pid":2,"state":"waiting","lastAt":1,"lastEvent":"Stop","lastTool":null,"startedAt":1,"tools":0,
      "bash":null,"alive":true,"calls":[],"idleS":10,"bashS":null,"pending":false,"reason":null,"stuck":false},
     {"session":"cccc3333","cwd":"/w/old","pid":3,"state":"ended","lastAt":1,"lastEvent":"SessionEnd","lastTool":null,"startedAt":1,"tools":0,
      "bash":null,"alive":false,"calls":[],"idleS":9000,"bashS":null,"pending":false,"reason":null,"stuck":false}]
    """
    guard let all = try? JSONDecoder().decode([ControlSession].self, from: Data(json.utf8)) else { expect("control: decodes", false, true); return }
    expect("control: decodes", all.count, 3)
    expect("control: ended sessions are not listed", SessionControlText.live(all).map(\.session), ["aaaa1111", "bbbb2222"])
    expect("control: folder name", all[0].folder, "shop")
    expect("control: bash line", SessionControlText.bash(all[0]) ?? "", "Bash 5 min: npm test")
    expect("control: no call, no line", SessionControlText.bash(all[1]) == nil, true)
    expect("control: spans", [SessionControlText.span(40), SessionControlText.span(300), SessionControlText.span(7200)], ["40 s", "5 min", "2 h"])
    let r1 = SessionControlText.newlyStuck(all, seen: [])
    expect("control: a newly stuck session is announced", r1.announce.map(\.session), ["aaaa1111"])
    let r2 = SessionControlText.newlyStuck(all, seen: r1.keep)
    expect("control: not twice for the same reason", r2.announce.count, 0)
    // The minutes in the reason grow: still the same hang, not news. Another kind of reason is.
    let later = try! JSONDecoder().decode([ControlSession].self, from: Data(json.replacingOccurrences(of: "Bash runs 5 min", with: "Bash runs 6 min").utf8))
    expect("control: not again a minute later", SessionControlText.newlyStuck(later, seen: r1.keep).announce.count, 0)
    let other = try! JSONDecoder().decode([ControlSession].self, from: Data(json.replacingOccurrences(of: "Bash runs 5 min", with: "no step for 25 min").utf8))
    expect("control: a different reason is news", SessionControlText.newlyStuck(other, seen: r1.keep).announce.map(\.session), ["aaaa1111"])
    expect("control: only what is still stuck is kept", SessionControlText.newlyStuck([all[1]], seen: r1.keep).keep.isEmpty, true)
    expect("control: abort list names the call", SessionControlText.abortList(all[0]), "• 5 min: npm test")
    // "End calls" names the confirmed calls: a young one (started while the question was open) is not ended.
    let two = try! JSONDecoder().decode([ControlSession].self, from: Data(json.replacingOccurrences(of:
        #"[{"pid":9,"ageS":300,"procs":2,"command":"npm test"}]"#, with: #"[{"pid":9,"ageS":300,"procs":2,"command":"npm test"},{"pid":12,"ageS":20,"procs":1,"command":"npm run migrate"}]"#).utf8))
    expect("control: abort list without the young call", SessionControlText.abortList(two[0]), "• 5 min: npm test")
    expect("control: abort names the listed pids", SessionControlText.abortArgs(two[0]), ["control", "abort", "aaaa1111", "--pid", "9", "--yes"])
}

/// The message never travels as an argument, where `ps` shows it.
@MainActor func suite_session_send_args() {
    final class Seen: @unchecked Sendable { var args: [String] = [] }
    let seen = Seen()
    Tool.testRunner = { args in seen.args = args; return Data() }
    defer { Tool.testRunner = nil }
    var done = false
    let s = controlSession()
    Task { @MainActor in _ = await SessionControlStore.shared.send(s, text: "a private note", reread: false); done = true }
    let end = Date().addingTimeInterval(5)
    while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    expect("control send: the text goes through stdin", seen.args, ["control", "send", "aaaa1111", "--stdin"])
}
