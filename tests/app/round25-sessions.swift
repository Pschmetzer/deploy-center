// App tests: round 25 (app), the Claude Code sessions window (docs/IDEEN-25-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round25_search() {
    // 1: the own name is searched too.
    let a = controlSession20("a")
    expect("25-1 by name", SessionControlText.matches(a, "login", label: "Login rework"), true)
    expect("25-1 name and folder", SessionControlText.matches(a, "shop rework", label: "Login rework"), true)
    expect("25-1 no name", SessionControlText.matches(a, "login"), false)
}

@MainActor func suite_round25_pace() {
    // 2: steps per hour, from 30 minutes and 10 steps on.
    let s = controlSession20("a", extra: #","startedAt":1000,"tools":30"#)
    expect("25-2 pace", SessionControlText.pace(s, now: Date(timeIntervalSince1970: 1000 + 7200)) ?? "nil", L("15 steps/h", "15 Schritte/h"))
    expect("25-2 too early", SessionControlText.pace(s, now: Date(timeIntervalSince1970: 1000 + 600)) ?? "nil", "nil")
    let few = controlSession20("b", extra: #","startedAt":1000,"tools":4"#)
    expect("25-2 too few steps", SessionControlText.pace(few, now: Date(timeIntervalSince1970: 1000 + 7200)) ?? "nil", "nil")
}

@MainActor func suite_round25_new() {
    // 3: new for five minutes after the start.
    let s = controlSession20("a", extra: #","startedAt":1000"#)
    expect("25-3 new", SessionControlText.isNew(s, now: Date(timeIntervalSince1970: 1000 + 120)), true)
    expect("25-3 not any more", SessionControlText.isNew(s, now: Date(timeIntervalSince1970: 1000 + 300)), false)
    expect("25-3 no start", SessionControlText.isNew(controlSession20("b"), now: Date()), false)
}

@MainActor func suite_round25_origin() {
    // 4: the origins present, and the list of one of them; an origin no longer there keeps all.
    let cli = controlSession20("c", extra: #","entrypoint":"cli""#)
    let code = controlSession20("v", extra: #","entrypoint":"claude-vscode""#)
    let none = controlSession20("n")
    expect("25-4 origins", SessionControlText.origins([cli, code, none, cli]), ["CLI", "VS Code"])
    expect("25-4 only VS Code", SessionControlText.byOrigin([cli, code, none], "VS Code").map(\.session), ["v"])
    expect("25-4 all", SessionControlText.byOrigin([cli, code], "").count, 2)
    expect("25-4 gone origin keeps all", SessionControlText.byOrigin([cli, none], "VS Code").count, 2)
}

@MainActor func suite_round25_memory() {
    // 5: over 8 GB together warns; at or below does not.
    let a = controlSession20("a", extra: #","mb":5000"#), b = controlSession20("b", extra: #","mb":3500"#)
    expect("25-5 heavy", SessionControlText.memoryHeavy([a, b]), true)
    expect("25-5 fine", SessionControlText.memoryHeavy([a]), false)
    expect("25-5 no figures", SessionControlText.memoryHeavy([controlSession20("c")]), false)
}

@MainActor func suite_round25_labels() {
    // 6: the question names how many.
    expect("25-6 one", SessionControlText.clearLabelsQuestion(1), L("Remove the one own name?", "Den einen eigenen Namen entfernen?"))
    expect("25-6 many", SessionControlText.clearLabelsQuestion(3), L("Remove all 3 own names?", "Alle 3 eigenen Namen entfernen?"))
}

@MainActor func suite_round25_test() {
    // 7: the result says where to look.
    expect("25-7 handed", SessionControlText.testResult(true).contains(L("System Settings", "Systemeinstellungen")), true)
    expect("25-7 held back", SessionControlText.testResult(false).contains(L("quiet hours", "Ruhezeiten")), true)
}

@MainActor func suite_round25_waitingfirst() {
    // 8: stuck, then waiting, then the rest; the order inside each part stays.
    let s = controlSession("s", state: "working", stuck: true)
    let b1 = controlSession("b1", state: "working"), w1 = controlSession("w1", state: "waiting")
    let b2 = controlSession("b2", state: "working"), w2 = controlSession("w2", state: "waiting")
    expect("25-8 on", SessionControlText.waitingFirst([b1, w1, s, b2, w2], true).map(\.session), ["s", "w1", "w2", "b1", "b2"])
    expect("25-8 off", SessionControlText.waitingFirst([b1, w1], false).map(\.session), ["b1", "w1"])
}
