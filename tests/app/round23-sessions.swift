// App tests: round 23 (app), the Claude Code sessions window (docs/IDEEN-23-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift.

import AppKit

@MainActor func suite_round23_templates() {
    // 1: own templates after the fixed ones; trimmed, each once, no secrets, at most ten.
    let fixed = SessionControlText.templates
    let all = SessionControlText.allTemplates(custom: "  Write the changelog line.\n\nWrite the changelog line.\nuse Authorization: Bearer abc.def-123456 for it\n" + fixed[0])
    expect("23-1 fixed first", Array(all.prefix(fixed.count)), fixed)
    expect("23-1 own added once, trimmed, no secret", Array(all.dropFirst(fixed.count)), ["Write the changelog line."])
    expect("23-1 nothing own", SessionControlText.allTemplates(custom: "").count, fixed.count)
    let many = (1...15).map { "Step \($0)" }.joined(separator: "\n")
    expect("23-1 at most ten own", SessionControlText.allTemplates(custom: many).count, fixed.count + 10)
}

@MainActor func suite_round23_drafts() {
    // 2: a cancelled text is kept per session; an empty or sent one removes it.
    let kept = SessionControlText.keepDraft("Also check the cache", for: "a", in: ["b": "other"])
    expect("23-2 kept", kept["a"] ?? "nil", "Also check the cache")
    expect("23-2 others stay", kept["b"] ?? "nil", "other")
    expect("23-2 blank removes", SessionControlText.keepDraft("  \n", for: "a", in: kept)["a"] ?? "nil", "nil")
    expect("23-2 sent removes", SessionControlText.keepDraft("", for: "a", in: kept).count, 1)
    // A refused send comes back as the draft; a newer draft written meanwhile is kept too, first.
    expect("23-2 refused send restored", SessionControlText.restoreDraft("A", for: "a", in: [:])["a"] ?? "nil", "A")
    expect("23-2 refused send after a newer draft", SessionControlText.restoreDraft("A", for: "a", in: ["a": "B"])["a"] ?? "nil", "B\n\nA")
}

@MainActor func suite_round23_ended() {
    // 3: a session live at the last look and ended now is announced once; not on the first look, not when muted.
    let a = controlSession20("a"), b = controlSession20("b", state: "ended"), c = controlSession20("c", state: "gone")
    let first = SessionControlText.newlyEnded([a, b], seen: nil, muted: [])
    expect("23-3 first look silent", first.announce.count, 0)
    expect("23-3 live remembered", first.keep.sorted(), ["a"])
    let next = SessionControlText.newlyEnded([b, c], seen: ["b", "c"], muted: [])
    expect("23-3 ended and gone announced", next.announce.map(\.session), ["b", "c"])
    expect("23-3 nothing live kept", next.keep.count, 0)
    expect("23-3 muted not announced", SessionControlText.newlyEnded([b, c], seen: ["b", "c"], muted: ["c"]).announce.map(\.session), ["b"])
    expect("23-3 not seen live, not announced", SessionControlText.newlyEnded([b], seen: ["a"], muted: []).announce.count, 0)
}

@MainActor func suite_round23_load() {
    // 4: most CPU first, the stuck ones on top, sessions without figures last.
    let low = controlSession20("low", extra: #","cpu":12.5,"mb":300"#)
    let high = controlSession20("high", extra: #","cpu":180,"mb":900"#)
    let none = controlSession20("none")
    let tie = controlSession20("tie", extra: #","cpu":12.5,"mb":800"#)
    let stuck = controlSession("s", state: "working", stuck: true)
    expect("23-4 by load", SessionControlText.byLoad([none, low, stuck, high, tie]).map(\.session), ["s", "high", "tie", "low", "none"])
    expect("23-4 picker: load", SessionControlText.ordered([low, high], by: "load").map(\.session), ["high", "low"])
    expect("23-4 picker: usual order kept", SessionControlText.ordered([low, high], by: "folder").map(\.session), ["low", "high"])
}

@MainActor func suite_round23_quiet() {
    // 5: quiet = over two hours without a step and nothing waits on the person; pinned ones stay.
    let old = controlSession("old", state: "working", idleS: 9000)
    let fresh = controlSession("fresh", state: "working", idleS: 600)
    let waits = controlSession("waits", state: "waiting", idleS: 9000)
    let hangs = controlSession("hangs", state: "working", idleS: 9000, stuck: true)
    expect("23-5 old is quiet", SessionControlText.isQuiet(old), true)
    expect("23-5 fresh is not", SessionControlText.isQuiet(fresh), false)
    expect("23-5 waiting is not", SessionControlText.isQuiet(waits), false)
    expect("23-5 stuck is not", SessionControlText.isQuiet(hangs), false)
    let r = SessionControlText.hidingQuiet([old, fresh, waits], true, pinned: [])
    expect("23-5 hidden", r.shown.map(\.session), ["fresh", "waits"])
    expect("23-5 hidden count", r.hidden, 1)
    expect("23-5 pinned stays", SessionControlText.hidingQuiet([old, fresh], true, pinned: ["old"]).hidden, 0)
    expect("23-5 off", SessionControlText.hidingQuiet([old, fresh], false, pinned: []).shown.count, 2)
    expect("23-5 text", SessionControlText.quietHidden(2), L("2 quiet sessions hidden (nothing done for over 2 h)", "2 ruhige Sitzungen ausgeblendet (seit über 2 h nichts getan)"))
}

@MainActor func suite_round23_resume() {
    // 6: the resume command, the folder quoted; nothing for an odd ID.
    func at(_ id: String, _ cwd: String) -> ControlSession {
        let json = #"{"session":"\#(id)","cwd":"\#(cwd)","pid":1,"state":"ended","lastAt":1,"lastEvent":null,"lastTool":null,"bash":null,"alive":false,"calls":[],"idleS":null,"bashS":null,"pending":false,"reason":null,"stuck":false}"#
        return try! JSONDecoder().decode(ControlSession.self, from: Data(json.utf8))
    }
    expect("23-6 plain", SessionControlText.resumeCommand(controlSession20("ab-12")) ?? "nil", "cd '/w/shop' && claude --resume ab-12")
    expect("23-6 quote in the folder", SessionControlText.resumeCommand(at("ab-12", "/w/it's here")) ?? "nil", #"cd '/w/it'\''s here' && claude --resume ab-12"#)
    expect("23-6 odd ID", SessionControlText.resumeCommand(at("ab;rm", "/w/shop")) ?? "nil", "nil")
    expect("23-6 no folder", SessionControlText.resumeCommand(at("ab-12", "")) ?? "nil", "nil")
    expect("23-6 nothing in demo mode", SessionControlText.resumeCommand(controlSession20("ab-12"), demo: true) ?? "nil", "nil")
}

@MainActor func suite_round23_rowtext() {
    // 7: one row as a line for a chat; the command masked.
    expect("23-7 running", SessionControlText.rowText(controlSession20("a", bash: "npm test")),
           L("shop · working · Bash 4 min: npm test", "shop · arbeitet · Bash 4 min: npm test"))
    expect("23-7 waiting", SessionControlText.rowText(controlSession("w", state: "waiting", idleS: 900)),
           L("shop · waiting · last step 15 min ago · Waiting for you for 15 min", "shop · wartet · letzter Schritt vor 15 min · Wartet seit 15 min auf dich"))
    let secret = SessionControlText.rowText(controlSession20("s", bash: "curl -H 'Authorization: Bearer abc.def-123456' x"))
    expect("23-7 secret masked", secret.contains("abc.def-123456"), false)
    expect("23-7 one line", SessionControlText.rowText(controlSession20("n", bash: "a\\nb")).contains("\n"), false)
}

@MainActor func suite_round23_again() {
    // 8: the last message, offered only when the field does not hold it already.
    expect("23-8 offered", SessionControlText.againText(last: "Run the tests.", current: "") ?? "nil", "Run the tests.")
    expect("23-8 already there", SessionControlText.againText(last: "Run the tests.", current: "Run the tests.") ?? "nil", "nil")
    expect("23-8 nothing sent", SessionControlText.againText(last: nil, current: "") ?? "nil", "nil")
}
