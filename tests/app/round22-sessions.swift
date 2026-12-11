// App tests: round 22 (app), the Claude Code sessions window (docs/IDEEN-22-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift.

import AppKit

@MainActor func suite_round22_sessions() {
    // 1: muted sessions are left out of the notifications, and stay muted only while they live.
    let a = controlSession20("a"), b = controlSession20("b")
    expect("22-1 muted left out", SessionControlText.unmuted([a, b], muted: ["a"]).map(\.session), ["b"])
    expect("22-1 nothing muted", SessionControlText.unmuted([a, b], muted: []).count, 2)
    expect("22-1 ended sessions are forgotten", SessionControlText.pruneMuted(["a", "gone"], live: [a, b]).sorted(), ["a"])
}

@MainActor func suite_round22_pin() {
    // 2: pinned sessions right after the stuck ones; the order inside each part stays.
    let s = controlSession("s", state: "working", stuck: true)
    let list = [s, controlSession20("a"), controlSession20("b"), controlSession20("c")]
    expect("22-2 pinned after stuck", SessionControlText.pinnedFirst(list, pinned: ["c"]).map(\.session), ["s", "c", "a", "b"])
    expect("22-2 nothing pinned", SessionControlText.pinnedFirst(list, pinned: []).map(\.session), ["s", "a", "b", "c"])
    expect("22-2 a stuck pinned one stays with the stuck", SessionControlText.pinnedFirst(list, pinned: ["s", "b"]).map(\.session), ["s", "b", "a", "c"])
}

@MainActor func suite_round22_label() {
    // 3: the own name of a session; never in demo mode.
    let a = controlSession20("a")
    expect("22-3 label", SessionControlText.label(a, labels: ["a": " Login rework "], demo: false) ?? "nil", "Login rework")
    expect("22-3 hidden in demo mode", SessionControlText.label(a, labels: ["a": "Login rework"], demo: true) ?? "nil", "nil")
    expect("22-3 none", SessionControlText.label(a, labels: [:], demo: false) ?? "nil", "nil")
    expect("22-3 cut", SessionControlText.label(a, labels: ["a": String(repeating: "x", count: 50)], demo: false)?.count ?? 0, 41)
}

@MainActor func suite_round22_origin() {
    // 4: where a session runs.
    let o = { (e: String) in SessionControlText.origin(controlSession20(extra: #","entrypoint":"\#(e)""#)) ?? "nil" }
    expect("22-4 cli", o("cli"), "CLI")
    expect("22-4 vs code", o("claude-vscode"), "VS Code")
    expect("22-4 desktop", o("claude-desktop"), "Desktop")
    expect("22-4 sdk", o("sdk-ts"), "SDK")
    expect("22-4 empty", o(""), "nil")
    expect("22-4 none", SessionControlText.origin(controlSession20()) ?? "nil", "nil")
}

@MainActor func suite_round22_waiting() {
    // 5: only the waiting sessions (not stuck ones).
    let list = [controlSession20("a", state: "waiting"), controlSession20("b", state: "working"), controlSession("c", state: "waiting", stuck: true)]
    expect("22-5 only waiting", SessionControlText.onlyWaiting(list, true).map(\.session), ["a"])
    expect("22-5 off keeps all", SessionControlText.onlyWaiting(list, false).count, 3)
    expect("22-5 title", SessionControlText.onlyWaitingTitle(2), L("Only waiting (2)", "Nur wartende (2)"))
}

@MainActor func suite_round22_status() {
    // 6: the one-click question, not while a message waits.
    expect("22-6 the status template", SessionControlText.statusQuestion, L("What is the status? Answer in three lines.", "Wie ist der Stand? Antworte in drei Zeilen."))
    expect("22-6 can ask", SessionControlText.canAskStatus(controlSession20()), true)
    expect("22-6 not while a message waits", SessionControlText.canAskStatus(controlSession20(pending: true)), false)
    expect("22-6 not an ended session", SessionControlText.canAskStatus(controlSession20(state: "ended")), false)
}

@MainActor func suite_round22_totals() {
    // 7: the sessions added up, from two with figures on.
    let a = controlSession20("a", extra: #","cpu":120.4,"mb":1024"#), b = controlSession20("b", extra: #","cpu":200,"mb":2048"#)
    expect("22-7 totals", SessionControlText.totals([a, b]) ?? "nil", L("All sessions: ", "Alle Sitzungen: ") + "CPU 320 % · " + PerfText.gb(3072))
    expect("22-7 one session: none", SessionControlText.totals([a]) ?? "nil", "nil")
    expect("22-7 no figures", SessionControlText.totals([controlSession20("a"), controlSession20("b")]) ?? "nil", "nil")
}

@MainActor func suite_round22_transcript() {
    // 8: the transcript file, only when it exists.
    let s = controlSession20(extra: #","transcript":"/w/.claude/projects/shop/x.jsonl""#)
    expect("22-8 existing file", SessionControlText.transcriptURL(s, exists: { _ in true })?.lastPathComponent ?? "nil", "x.jsonl")
    expect("22-8 gone", SessionControlText.transcriptURL(s, exists: { _ in false }) == nil, true)
    expect("22-8 relative path", SessionControlText.transcriptURL(controlSession20(extra: #","transcript":"x.jsonl""#), exists: { _ in true }) == nil, true)
    expect("22-8 none", SessionControlText.transcriptURL(controlSession20(), exists: { _ in true }) == nil, true)
}
