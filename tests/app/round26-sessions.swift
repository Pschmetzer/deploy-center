// App tests: round 26 (app), the Claude Code sessions window (docs/IDEEN-26-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round26_event() {
    // 1: the last event in words; an unknown one by its name; none for none.
    expect("26-1 stop", SessionControlText.eventText("Stop") ?? "nil", L("Last: finished its step", "Zuletzt: hat ihren Schritt beendet"))
    expect("26-1 compact", SessionControlText.eventText("PreCompact") ?? "nil", L("Last: is compacting its context", "Zuletzt: verdichtet ihren Kontext"))
    expect("26-1 unknown", SessionControlText.eventText("NewHook") ?? "nil", L("Last: NewHook", "Zuletzt: NewHook"))
    expect("26-1 none", SessionControlText.eventText(nil) ?? "nil", "nil")
}

@MainActor func suite_round26_keys() {
    // 2: the sessions window has its own group in the shortcut list.
    let g = ShortcutCatalog.groups.first { $0.name == L("Claude Code sessions", "Claude-Code-Sitzungen") }
    expect("26-2 group", g != nil, true)
    expect("26-2 keys", g?.entries.map(\.keys) ?? [], ["⌘F", "⌘R", "⌘J", "⌘]  /  ⌘[", "esc"])
}

@MainActor func suite_round26_stopall() {
    // 3: from two stuck sessions on, a question naming each.
    let a = controlSession("a", state: "working", stuck: true), b = controlSession("b", state: "working", stuck: true)
    let busy = controlSession("c", state: "working")
    let q = SessionControlText.stopAllQuestion([a, busy, b])
    expect("26-3 title", q?.title ?? "nil", L("Ask 2 stuck sessions to stop?", "2 hängende Sitzungen stoppen lassen?"))
    expect("26-3 names both", q?.info.components(separatedBy: "• shop").count ?? 0, 3)
    expect("26-3 one stuck: none", SessionControlText.stopAllQuestion([a, busy]) == nil, true)
}

@MainActor func suite_round26_muted() {
    // 4: muted live sessions counted; ended ones not.
    let a = controlSession20("a"), b = controlSession20("b")
    expect("26-4 two", SessionControlText.mutedNote(["a", "b", "gone"], live: [a, b]) ?? "nil", L("2 sessions muted", "2 Sitzungen stumm geschaltet"))
    expect("26-4 one", SessionControlText.mutedNote(["a"], live: [a, b]) ?? "nil", L("1 session muted", "1 Sitzung stumm geschaltet"))
    expect("26-4 none", SessionControlText.mutedNote(["gone"], live: [a]) ?? "nil", "nil")
}

@MainActor func suite_round26_askcommand() {
    // 5: a question naming the running command, masked; none without one.
    expect("26-5 question", SessionControlText.commandQuestion(controlSession20("a", bash: "npm test")) ?? "nil",
           L("What is `npm test` doing, and how long will it take?", "Was macht `npm test` gerade, und wie lange dauert es noch?"))
    let secret = SessionControlText.commandQuestion(controlSession20("s", bash: "curl -H 'Authorization: Bearer abc.def-123456' x")) ?? ""
    expect("26-5 masked", secret.contains("abc.def-123456"), false)
    expect("26-5 none", SessionControlText.commandQuestion(controlSession20("n")) ?? "nil", "nil")
}

@MainActor func suite_round26_unread() {
    // 6: sessions with a message not picked up yet.
    let a = controlSession20("a", pending: true), b = controlSession20("b", pending: true), c = controlSession20("c")
    expect("26-6 two", SessionControlText.unreadNote([a, b, c]) ?? "nil", L("2 sessions have not read their message yet", "2 Sitzungen haben ihre Nachricht noch nicht gelesen"))
    expect("26-6 none", SessionControlText.unreadNote([c]) ?? "nil", "nil")
}

@MainActor func suite_round26_targets() {
    // 7: the receivers by folder, at most six named.
    let one = [controlSession("a", state: "waiting"), controlSession("b", state: "waiting")]
    expect("26-7 two", SessionControlText.targetsLine(one), L("To: shop, shop", "An: shop, shop"))
    let many = (1...8).map { controlSession("w\($0)", state: "waiting") }
    expect("26-7 cut", SessionControlText.targetsLine(many).hasSuffix(" …"), true)
    // Several at once: the unticked ones are left out, nothing unticked means all of the waiting.
    let waiting = SessionControlText.waitingTargets(many)
    expect("all waiting: nothing unticked is everyone", SessionControlText.pickedTargets(many, without: []).count, waiting.count)
    expect("all waiting: an unticked session gets nothing", SessionControlText.pickedTargets(many, without: Set(waiting.prefix(1).map(\.session))).contains { $0.session == waiting.first?.session }, false)
    expect("all waiting: the ready answer can be sent", SessionControlText.canSend(SessionControlText.nextStepAnswer), true)
}

@MainActor func suite_round26_escape() {
    // 8: Esc empties a search that holds something; the key is listed for the sessions window.
    expect("26-8 search set", EscapeClear.applies(search: "shop", onlyChanged: false), true)
    expect("26-8 nothing to clear", EscapeClear.applies(search: " ", onlyChanged: false), false)
    let g = ShortcutCatalog.groups.first { $0.name == L("Claude Code sessions", "Claude-Code-Sitzungen") }
    expect("26-8 listed", g?.entries.contains { $0.keys == "esc" } ?? false, true)
}
