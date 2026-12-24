// App tests: round 21 (app), the Claude Code sessions window (docs/IDEEN-21-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift.

import AppKit

@MainActor func suite_round21_sessions() {
    // 1: a permission question open for 5 minutes is announced once per session and question.
    let asks = { (since: Int, secs: Int) in controlSession20(extra: #","asking":{"kind":"permission","since":\#(since)},"askingS":\#(secs)"#) }
    let r1 = SessionControlText.newlyAsking([asks(100, 400)], seen: [])
    expect("21-1 announced", r1.announce.count, 1)
    expect("21-1 not twice", SessionControlText.newlyAsking([asks(100, 460)], seen: r1.keep).announce.count, 0)
    expect("21-1 a new question is news", SessionControlText.newlyAsking([asks(900, 400)], seen: r1.keep).announce.count, 1)
    expect("21-1 under 5 min", SessionControlText.newlyAsking([asks(100, 200)], seen: []).announce.count, 0)
    expect("21-1 choice: 1 minute announces a 200 s question", SessionControlText.newlyAsking([asks(100, 200)], seen: [], minutes: 1).announce.count, 1)
    expect("21-1 choice: 15 minutes holds a 400 s question back", SessionControlText.newlyAsking([asks(100, 400)], seen: [], minutes: 15).announce.count, 0)
    expect("21-1 choice: right away", SessionControlText.newlyAsking([asks(100, 0)], seen: [], minutes: 0).announce.count, 1)
    expect("21-1 choice: default is 5", SessionControlText.askDelayDefault, 5)
    expect("21-1 input is no permission question",
           SessionControlText.newlyAsking([controlSession20(extra: #","asking":{"kind":"input","since":1},"askingS":900"#)], seen: []).announce.count, 0)
    expect("21-1 answered: forgotten", SessionControlText.newlyAsking([controlSession20()], seen: r1.keep).keep.isEmpty, true)
}

@MainActor func suite_round21_runtime() {
    // 2: how long a session runs and how many steps it took.
    let s = controlSession20(extra: #","startedAt":1000,"tools":34"#)
    let now = Date(timeIntervalSince1970: 1000 + 7200)
    expect("21-2 runtime and steps", SessionControlText.runtime(s, now: now) ?? "nil", L("running 2 h · 34 steps", "läuft seit 2 h · 34 Schritte"))
    expect("21-2 one step", SessionControlText.runtime(controlSession20(extra: #","startedAt":1000,"tools":1"#), now: now) ?? "nil",
           L("running 2 h · 1 step", "läuft seit 2 h · 1 Schritt"))
    expect("21-2 no steps yet", SessionControlText.runtime(controlSession20(extra: #","startedAt":1000"#), now: now) ?? "nil", L("running 2 h", "läuft seit 2 h"))
    expect("21-2 no start", SessionControlText.runtime(controlSession20(), now: now) ?? "nil", "nil")
}

@MainActor func suite_round21_folder() {
    // 3: two or more sessions in one folder (the helper's sessions all work in /w/shop).
    let two = [controlSession20("a"), controlSession20("b")]
    expect("21-3 shared", SessionControlText.sameFolder(two)["/w/shop"] ?? 0, 2)
    expect("21-3 alone", SessionControlText.sameFolder([controlSession20("a")]).isEmpty, true)
    expect("21-3 text", SessionControlText.sameFolderText(2), L("2 sessions in this folder", "2 Sitzungen in diesem Ordner"))
}

@MainActor func suite_round21_all() {
    // 4: the waiting sessions, and the question that names them.
    let all = [controlSession20("a", state: "waiting"), controlSession20("b", state: "working"), controlSession20("c", state: "waiting"),
               controlSession20("d", state: "ended")]
    let t = SessionControlText.waitingTargets(all)
    expect("21-4 only waiting and live", t.map(\.session), ["a", "c"])
    let q = SessionControlText.allQuestion(t)
    expect("21-4 title counts", q.title, L("Queue this message for 2 waiting sessions?", "Diese Nachricht für 2 wartende Sitzungen vormerken?"))
    expect("21-4 names each folder", q.info.components(separatedBy: "\n").filter { $0 == "• shop" }.count, 2)
}

@MainActor func suite_round21_title() {
    // 5: the window title names what needs a look.
    let base = L("Claude Code sessions", "Claude-Code-Sitzungen")
    expect("21-5 plain", SessionControlText.windowTitle([controlSession20()]), base)
    expect("21-5 one stuck", SessionControlText.windowTitle([controlSession("a", state: "working", stuck: true)]), base + " – " + L("1 stuck", "1 hängt"))
    expect("21-5 waits for an answer", SessionControlText.windowTitle([controlSession20(extra: #","asking":{"kind":"permission","since":1}"#)]),
           base + " – " + L("1 waits for your answer", "1 wartet auf deine Antwort"))
}

@MainActor func suite_round21_interval() {
    // 6: faster while the window is open.
    expect("21-6 window open", SessionControlText.interval(windowOpen: true), 5)
    expect("21-6 window closed", SessionControlText.interval(windowOpen: false), 20)
}

@MainActor func suite_round21_command() {
    // 7: the running command, whole and masked.
    expect("21-7 command", SessionControlText.copyableCommand(controlSession20(bash: "npm test -- --watch=false")) ?? "nil", "npm test -- --watch=false")
    expect("21-7 masked", (SessionControlText.copyableCommand(controlSession20(bash: "curl -H 'Authorization: Bearer abc.def-123456' x")) ?? "").contains("abc.def"), false)
    expect("21-7 no call", SessionControlText.copyableCommand(controlSession20()) ?? "nil", "nil")
}

@MainActor func suite_round21_recent() {
    // 8: the last three handovers for the message sheet, newest first.
    let entries = (1...4).map { #"{"at":\#(1000 + $0),"event":"UserPromptSubmit","text":"m\#($0)"}"# }.joined(separator: ",")
    let log = try! JSONDecoder().decode(ControlLog.self, from: Data(#"{"session":"x","delivered":[\#(entries)]}"#.utf8))
    let r = SessionControlText.recentHanded(log)
    expect("21-8 three", r.count, 3)
    expect("21-8 newest first", r.first?.hasSuffix(" · m4") ?? false, true)
    expect("21-8 the oldest left out", r.contains { $0.hasSuffix(" · m1") }, false)
    expect("21-8 none", SessionControlText.recentHanded(ControlLog(session: "x", delivered: [])).count, 0)
}
