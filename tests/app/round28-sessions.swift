// App tests: round 28 (app), the Claude Code sessions window (docs/IDEEN-28-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round28_steps() {
    // 1: steps since the message; nothing before a step or without counts.
    expect("28-1 steps", SessionControlText.stepsSince(atSend: 30, now: 42) ?? "nil", L("since then 12 steps", "seitdem 12 Schritte"))
    expect("28-1 one", SessionControlText.stepsSince(atSend: 30, now: 31) ?? "nil", L("since then 1 step", "seitdem 1 Schritt"))
    expect("28-1 none yet", SessionControlText.stepsSince(atSend: 30, now: 30) ?? "nil", "nil")
    expect("28-1 no counts", SessionControlText.stepsSince(atSend: nil, now: 30) ?? "nil", "nil")
}

@MainActor func suite_round28_pickedup() {
    // 2: picked up once nothing waits unread.
    expect("28-2 picked up", SessionControlText.pickedUp(pending: false) ?? "nil", L("picked up", "abgeholt"))
    expect("28-2 still waiting", SessionControlText.pickedUp(pending: true) ?? "nil", "nil")
}

@MainActor func suite_round28_sentline() {
    // 1 and 2 together on one line.
    let at = Date(timeIntervalSince1970: 1000)
    let line = SessionControlText.sentLine("Run the tests.", at: at, now: at.addingTimeInterval(180), pending: false, toolsAtSend: 5, tools: 8)
    expect("28 sent line", line, SessionControlText.sentNote("Run the tests.", at: at, now: at.addingTimeInterval(180)) + " · "
           + L("picked up", "abgeholt") + " · " + L("since then 3 steps", "seitdem 3 Schritte"))
    expect("28 sent line, waiting", SessionControlText.sentLine("x", at: at, now: at, pending: true, toolsAtSend: nil, tools: nil),
           SessionControlText.sentNote("x", at: at, now: at))
}

@MainActor func suite_round28_pid() {
    // 3: the process ID for the tooltip.
    expect("28-3 pid", SessionControlText.pidHelp(controlSession20("a")) ?? "nil", L("Process ID 1, as Activity Monitor shows it", "Prozess-ID 1, wie die Aktivitätsanzeige sie zeigt"))
}

@MainActor func suite_round28_terminal() {
    // 4: Terminal opens in the folder only where the folder button shows (an existing absolute path).
    expect("28-4 app", SessionControlText.terminalApp, "com.apple.Terminal")
    expect("28-4 existing folder", SessionControlText.folderURL(controlSession20("a"), exists: { _ in true })?.path ?? "nil", "/w/shop")
}

@MainActor func suite_round28_bar() {
    // 5: the way to the limit, 0 to 1; none without a call or a limit.
    let half = controlSession20("a", bash: "npm test", extra: #","stuckAfterMin":8"#)  // bashS 240 of 480
    expect("28-5 half", SessionControlText.limitFraction(half) ?? -1, 0.5)
    let over = controlSession20("b", bash: "npm test", extra: #","stuckAfterMin":2"#)
    expect("28-5 capped", SessionControlText.limitFraction(over) ?? -1, 1.0)
    expect("28-5 no limit", SessionControlText.limitFraction(controlSession20("c", bash: "npm test")) == nil, true)
}

@MainActor func suite_round28_tokens() {
    // 6: state words in the search.
    let stuck = controlSession("s", state: "working", stuck: true), waits = controlSession("w", state: "waiting")
    let works = controlSession("k", state: "working")
    expect("28-6 is:stuck", [stuck, waits, works].filter { SessionControlText.matches($0, "is:stuck") }.map(\.session), ["s"])
    expect("28-6 is:waiting", [stuck, waits, works].filter { SessionControlText.matches($0, "IS:WAITING") }.map(\.session), ["w"])
    expect("28-6 is:working with a word", [stuck, waits, works].filter { SessionControlText.matches($0, "is:working shop") }.map(\.session), ["k"])
    expect("28-6 unknown token is text", SessionControlText.matches(works, "is:gone"), false)
}

@MainActor func suite_round28_ran() {
    // 7: how long an ended session ran.
    let json = #"{"session":"e","cwd":"/w/shop","pid":1,"state":"ended","lastAt":8200,"lastEvent":"SessionEnd","lastTool":null,"bash":null,"alive":false,"calls":[],"idleS":null,"bashS":null,"pending":false,"reason":null,"stuck":false,"startedAt":1000}"#
    let e = try! JSONDecoder().decode(ControlSession.self, from: Data(json.utf8))
    expect("28-7 ran", SessionControlText.ranFor(e) ?? "nil", L(" · ran 2 h", " · lief 2 h"))
    expect("28-7 no start", SessionControlText.ranFor(controlSession20("a", state: "ended")) ?? "nil", "nil")
    // A loop of `control list` (lib/x-control.sh): a hint on the row, a menu line, one notification key per loop.
    let lj = #"{"session":"l","cwd":"/w/shop","pid":1,"state":"working","lastAt":8200,"lastEvent":"PostToolUse","lastTool":"Bash","bash":null,"alive":true,"calls":[],"idleS":5,"bashS":null,"pending":false,"reason":null,"stuck":false,"loop":{"kind":"error","count":3,"what":"Error: expected 200 got 501"}}"#
    let lo = try! JSONDecoder().decode(ControlSession.self, from: Data(lj.utf8))
    expect("loop hint", SessionControlText.loopHint(lo) ?? "nil", L("In circles: the same error 3×", "Dreht sich im Kreis: derselbe Fehler 3×"))
    expect("loop key without numbers", SessionControlText.loopKey(lo) ?? "nil", "l:error:Error: expected # got #")
    expect("loop in the menu", SessionControlText.menuItems([lo]).map(\.id), ["l"])
    expect("no loop, no hint", SessionControlText.loopHint(e) ?? "nil", "nil")
}

@MainActor func suite_round28_copystuck() {
    // 8: the stuck rows, one per line.
    let a = controlSession("a", state: "working", stuck: true), b = controlSession("b", state: "working", stuck: true)
    let c = controlSession("c", state: "working")
    expect("28-8 two lines", SessionControlText.stuckText([a, c, b]).components(separatedBy: "\n").count, 2)
    expect("28-8 same as the row", SessionControlText.stuckText([a]), SessionControlText.rowText(a))
    expect("28-8 none", SessionControlText.stuckText([c]), "")
}

@MainActor func suite_round28_pageskey() {
    // 9: ⌥⌘T is in the shortcut sheet once, in the main list.
    expect("28-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘T" }.count, 1)
    expect("28-9 in the main list", ShortcutCatalog.groups.first?.entries.contains { $0.keys == "⌥⌘T" } ?? false, true)
}

@MainActor func suite_round28_budgetkey() {
    // 10: Vercel only; the draft as the sheet shows it.
    expect("28-10 vercel", ListKeys.canEditBudget(item(.vercel)), true)
    expect("28-10 not render", ListKeys.canEditBudget(item(.render)), false)
    expect("28-10 whole", ListKeys.budgetDraft(20), "20")
    expect("28-10 cents", ListKeys.budgetDraft(12.5), "12.50")
    expect("28-10 none", ListKeys.budgetDraft(nil), "")
    expect("28-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘B" }.count, 1)
}
