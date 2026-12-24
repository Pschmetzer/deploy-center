// App tests: round 20 (app), the Claude Code sessions window (docs/IDEEN-20-app.md). Called from tests/app/main.swift.

import AppKit

/// A session as `deploys control list --json` gives it, with the fields of round 20 added as raw JSON.
func controlSession20(_ id: String = "cccc3333", state: String = "working", bash: String? = nil, pending: Bool = false,
                      extra: String = "") -> ControlSession {
    let b = bash.map { #"{"command":"\#($0)","since":1}"# } ?? "null"
    let json = """
    {"session":"\(id)","cwd":"/w/shop","pid":1,"state":"\(state)","lastAt":1,"lastEvent":"Notification","lastTool":null,
     "bash":\(b),"alive":true,"calls":[],"idleS":60,"bashS":\(bash == nil ? "null" : "240"),"pending":\(pending),"reason":null,"stuck":false\(extra)}
    """
    return try! JSONDecoder().decode(ControlSession.self, from: Data(json.utf8))
}

@MainActor func suite_round20_sessions() {
    // The new fields decode, and a session without them still does.
    let full = controlSession20(extra: #","asking":{"kind":"permission","since":1},"askingS":180,"pendingS":30.5,"stuckAfterMin":20,"cpu":140.2,"mb":2150"#)
    expect("20 fields decode", full.askingS ?? -1, 180.0)
    expect("20 fields decode: limit", full.stuckAfterMin ?? -1, 20.0)
    expect("20 without the fields", controlSession20().asking == nil && controlSession20().cpu == nil, true)

    // 1: an open permission question is shown, never answered.
    expect("20-1 hint", SessionControlText.askingHint(full) ?? "nil", L("Waits 3 min for your answer in its terminal", "Wartet seit 3 min auf deine Antwort im Terminal"))
    expect("20-1 input, not permission", SessionControlText.askingHint(controlSession20(extra: #","asking":{"kind":"input","since":1},"askingS":60"#)), nil as String?)
    expect("20-1 nothing asked", SessionControlText.askingHint(controlSession20()), nil as String?)
    expect("20-1 ended session", SessionControlText.askingHint(controlSession20(state: "ended", extra: #","asking":{"kind":"permission","since":1}"#)), nil as String?)
}

@MainActor func suite_round20_unsend() {
    // 2: how long a message waits, when one does.
    expect("20-2 nothing waits", SessionControlText.pendingText(controlSession20(extra: #","pendingS":180"#)) ?? "nil", "nil")
    expect("20-2 waits 3 min", SessionControlText.pendingText(controlSession20(pending: true, extra: #","pendingS":180"#)) ?? "nil",
           L("message waiting 3 min", "Nachricht wartet seit 3 min"))
    expect("20-2 no age", SessionControlText.pendingText(controlSession20(pending: true)) ?? "nil", L("message waiting", "Nachricht wartet"))
    expect("20-2 a waiting session says when it reads", SessionControlText.pendingText(controlSession20(state: "waiting", pending: true)) ?? "nil",
           L("message waiting", "Nachricht wartet") + L(", read once you type there", ", wird gelesen, wenn du dort tippst"))
    expect("20-2 just now", SessionControlText.pendingText(controlSession20(pending: true, extra: #","pendingS":2"#)) ?? "nil", L("message waiting", "Nachricht wartet"))
}

@MainActor func suite_round20_handed() {
    // 3: what was handed over, newest first, masked and on one line.
    let json = #"{"session":"cccc3333","delivered":[{"at":1000,"event":"UserPromptSubmit","text":"first"},{"at":null,"event":"PreToolUse","text":"Authorization: Bearer abc.def-123456\nnext"}]}"#
    let log = try! JSONDecoder().decode(ControlLog.self, from: Data(json.utf8))
    let lines = SessionControlText.deliveredLines(log)
    expect("20-3 two lines", lines.count, 2)
    expect("20-3 newest first, no time", lines[0].hasPrefix("? · PreToolUse · "), true)
    expect("20-3 masked", lines[0].contains("abc.def"), false)
    expect("20-3 one line", lines[0].contains("\n"), false)
    expect("20-3 oldest last, with its time", lines[1], uiTime(Date(timeIntervalSince1970: 1000)) + " · UserPromptSubmit · first")
    expect("20-3 nothing handed over", SessionControlText.deliveredLines(ControlLog(session: "x", delivered: [])).count, 0)
}

@MainActor func suite_round20_limit() {
    // 4: the Bash call against its limit (the helper's call runs 240 s).
    let lim = { (m: Int) in controlSession20(bash: "npm test", extra: #","stuckAfterMin":\#(m)"#) }
    expect("20-4 well below", SessionControlText.limitLevel(lim(20)) ?? -1, 0)
    expect("20-4 three quarters", SessionControlText.limitLevel(lim(5)) ?? -1, 1)
    expect("20-4 past it", SessionControlText.limitLevel(lim(4)) ?? -1, 2)
    expect("20-4 text", SessionControlText.limitText(lim(20)) ?? "nil", L(" · limit 20 min", " · Grenze 20 min"))
    expect("20-4 no limit", SessionControlText.limitLevel(controlSession20(bash: "npm test")) ?? -1, -1)
    expect("20-4 no call", SessionControlText.limitText(controlSession20(extra: #","stuckAfterMin":20"#)) ?? "nil", "nil")
}

@MainActor func suite_round20_usage() {
    // 5: CPU and memory, and when they stand out.
    let s = controlSession20(extra: #","cpu":140.4,"mb":2150"#)
    expect("20-5 both", SessionControlText.usage(s) ?? "nil", "CPU 140 % · " + PerfText.gb(2150))
    expect("20-5 only memory", SessionControlText.usage(controlSession20(extra: #","mb":300"#)) ?? "nil", "300 MB")
    expect("20-5 none", SessionControlText.usage(controlSession20()) ?? "nil", "nil")
    expect("20-5 not heavy", SessionControlText.heavy(s), false)
    expect("20-5 heavy CPU", SessionControlText.heavy(controlSession20(extra: #","cpu":250"#)), true)
    expect("20-5 heavy memory", SessionControlText.heavy(controlSession20(extra: #","mb":5000"#)), true)
}

@MainActor func suite_round20_reasons() {
    // 6: the CLI's reasons in the app's language; anything else as it came.
    expect("20-6 Bash call", SessionControlText.reasonText("a Bash call runs for 25 min, its limit is 20 (a hung test, a watcher, or an approval nobody gave)"),
           L("a Bash call runs for 25 min, its limit is 20 (a hung test, a watcher, or an approval nobody gave)",
             "ein Bash-Aufruf läuft seit 25 min, seine Grenze ist 20 (ein hängender Test, ein Watcher oder eine Freigabe, die niemand gab)"))
    expect("20-6 permission", SessionControlText.reasonText("no answer to a permission question for 31 min, or the approved call hangs (its limit is 30)"),
           L("no answer to a permission question for 31 min, or the approved call hangs (its limit is 30)",
             "seit 31 min keine Antwort auf eine Berechtigungsfrage, oder der freigegebene Aufruf hängt (seine Grenze ist 30)"))
    expect("20-6 no step", SessionControlText.reasonText("no step for 22 min"), L("no step for 22 min", "seit 22 min kein Schritt"))
    expect("20-6 unknown stays", SessionControlText.reasonText("something new"), "something new")
}

@MainActor func suite_round20_limits() {
    // 7: the limits by command word, sorted by name.
    let l = try! JSONDecoder().decode([String: Double].self, from: Data(#"{"xcodebuild":45,"docker build":30,"Gradle":30}"#.utf8))
    expect("20-7 lines", SessionControlText.limitLines(l), ["docker build · 30 min", "Gradle · 30 min", "xcodebuild · 45 min"])
    expect("20-7 none", SessionControlText.limitLines([:]).count, 0)
}

@MainActor func suite_round20_menu() {
    // 8: the menu line names the folder when exactly one session hangs.
    let stuck = { (id: String) in controlSession(id, state: "working", stuck: true) }
    expect("20-8 one hangs", SessionControlText.summary([stuck("a"), controlSession("b")]),
           L("Claude Code: 2 live, shop hangs", "Claude Code: 2 aktiv, shop hängt"))
    expect("20-8 two hang: counted", SessionControlText.summary([stuck("a"), stuck("b")]),
           L("Claude Code: 2 live, 2 stuck", "Claude Code: 2 aktiv, 2 hängen"))
    expect("20-8 none hangs", SessionControlText.summary([controlSession("b")]), L("Claude Code: 1 live", "Claude Code: 1 aktiv"))
}
