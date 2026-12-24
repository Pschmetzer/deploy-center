// App tests: round 27 (app), the Claude Code sessions window (docs/IDEEN-27-app.md). Called from tests/app/main.swift.
// `controlSession20(...)` comes from round20-sessions.swift, `controlSession(...)` from round18-sessions.swift.

import AppKit

@MainActor func suite_round27_wait() {
    // 1: waiting 15 min or more; once per wait; silent on the first look; not muted.
    let long = controlSession("long", state: "waiting", idleS: 1000)
    let short = controlSession("short", state: "waiting", idleS: 300)
    let first = SessionControlText.newlyLongWaiting([long, short], seen: nil, muted: [])
    expect("27-1 first look silent", first.announce.count, 0)
    expect("27-1 remembered", first.keep.count, 1)
    expect("27-1 new wait announced", SessionControlText.newlyLongWaiting([long, short], seen: [], muted: []).announce.map(\.session), ["long"])
    expect("27-1 once per wait", SessionControlText.newlyLongWaiting([long], seen: first.keep, muted: []).announce.count, 0)
    expect("27-1 muted", SessionControlText.newlyLongWaiting([long], seen: [], muted: ["long"]).announce.count, 0)
    // After a minute Claude Code's idle reminder sets asking (input) and lastAt: the wait still counts from the Stop.
    func reminded(_ kind: String) -> ControlSession {
        let json = """
        {"session":"r","cwd":"/w/shop","pid":1,"state":"waiting","lastAt":2000,"lastEvent":"Notification","alive":true,"calls":[],
         "idleS":30,"pending":false,"stuck":false,"asking":{"kind":"\(kind)","since":2000},"waitingSince":1000,"waitingS":1030}
        """
        return try! JSONDecoder().decode(ControlSession.self, from: Data(json.utf8))
    }
    expect("27-1 idle reminder still announced", SessionControlText.newlyLongWaiting([reminded("input")], seen: [], muted: []).announce.count, 1)
    expect("27-1 one key per wait", SessionControlText.newlyLongWaiting([reminded("input")], seen: [], muted: []).keep, ["r:1000"])
    expect("27-1 a permission question is not a wait", SessionControlText.newlyLongWaiting([reminded("permission")], seen: [], muted: []).announce.count, 0)
    // The session-automation window lists what an action touches before it runs.
    let flowJSON = Data(##"{"waiting":3,"sessions":[{"id":"a","title":"Fix shop","folder":"/w/shop","account":"x","idleMin":5,"prs":["#1 merged"],"suggest":"archive"},{"id":"b","title":"Docs","folder":"/w/docs","prs":[],"suggest":"nudge"},{"id":"c","title":"Open","folder":"/w/o","suggest":"open"}]}"##.utf8)
    let flowRows = SessionFlowRules.rows(flowJSON)
    expect("session flow: archive lists only the done ones", SessionFlowRules.affected(flowRows, action: ["waiting-sessions", "--archive"]).map(\.id), ["a"])
    expect("session flow: nudge lists only the nudges", SessionFlowRules.affected(flowRows, action: ["waiting-sessions", "--nudge"]).map(\.id), ["b"])
    expect("session flow: a line names title, folder and PRs", SessionFlowRules.line(flowRows[0]), "Fix shop — shop (#1 merged)")
    expect("session flow: text that is no JSON gives no rows", SessionFlowRules.rows(Data("oops".utf8)).count, 0)
    // The wait is a choice: right away, 1, 5 or 15 minutes; the default stays 15.
    expect("27-1 choice: 5 min announces a 1000 s wait, not a 200 s one", SessionControlText.newlyLongWaiting([long, controlSession("brief", state: "waiting", idleS: 200)], seen: [], muted: [], minutes: 5).announce.map(\.session), ["long"])
    expect("27-1 choice: right away announces both", SessionControlText.newlyLongWaiting([long, short], seen: [], muted: [], minutes: 0).announce.count, 2)
    expect("27-1 choice: 1 minute", SessionControlText.newlyLongWaiting([controlSession("m", state: "waiting", idleS: 70)], seen: [], muted: [], minutes: 1).announce.count, 1)
    expect("27-1 choice: default is 15", SessionControlText.longWaitDelayDefault, 15)
    expect("27-1 choice: a foreign saved value falls back", { () -> Int in
        let d = UserDefaults(suiteName: "wait-choice-test")!; d.removePersistentDomain(forName: "wait-choice-test")
        d.set(7, forKey: "k"); return SessionControlText.delay(d, key: "k", fallback: 15) }(), 15)
    expect("27-1 choice: a saved right-away is kept", { () -> Int in
        let d = UserDefaults(suiteName: "wait-choice-test")!; d.removePersistentDomain(forName: "wait-choice-test")
        d.set(0, forKey: "k"); return SessionControlText.delay(d, key: "k", fallback: 15) }(), 0)
}

@MainActor func suite_round27_name() {
    // 2: by own name, else folder; stuck on top; no names in demo mode.
    let a = controlSession20("a"), b = controlSession20("b"), s = controlSession("s", state: "working", stuck: true)
    let labels = ["a": "Zebra", "b": "Alpha"]
    expect("27-2 by name", SessionControlText.byName([a, s, b], labels: labels, demo: false).map(\.session), ["s", "b", "a"])
    expect("27-2 folder without name", SessionControlText.byName([a, b], labels: ["a": "Zebra"], demo: false).map(\.session), ["b", "a"])
    expect("27-2 demo ignores names", SessionControlText.byName([b, a], labels: labels, demo: true).map(\.session), ["a", "b"])
    expect("27-2 picker", SessionControlText.ordered([a, b], by: "name", labels: labels).map(\.session), ["b", "a"])
}

@MainActor func suite_round27_endedresume() {
    // 3: an ended session in "Just ended" still has its resume command.
    let e = controlSession20("ab-12", state: "ended")
    expect("27-3 ended listed", SessionControlText.recentlyEnded([e], now: Date(timeIntervalSince1970: 60)).count, 1)
    expect("27-3 resume", SessionControlText.resumeCommand(e) ?? "nil", "cd '/w/shop' && claude --resume ab-12")
}

@MainActor func suite_round27_transcript() {
    // 4: the transcript path, never in demo mode, only absolute.
    let s = controlSession20("a", extra: #","transcript":"/w/.claude/a.jsonl""#)
    expect("27-4 path", SessionControlText.copyableTranscript(s, demo: false) ?? "nil", "/w/.claude/a.jsonl")
    expect("27-4 demo", SessionControlText.copyableTranscript(s, demo: true) ?? "nil", "nil")
    expect("27-4 none", SessionControlText.copyableTranscript(controlSession20("b"), demo: false) ?? "nil", "nil")
}

@MainActor func suite_round27_pinned() {
    // 5: only the pinned ones; with none pinned the list stays whole.
    let a = controlSession20("a"), b = controlSession20("b")
    expect("27-5 only pinned", SessionControlText.onlyPinned([a, b], true, pinned: ["b"]).map(\.session), ["b"])
    expect("27-5 none pinned", SessionControlText.onlyPinned([a, b], true, pinned: []).count, 2)
    expect("27-5 off", SessionControlText.onlyPinned([a, b], false, pinned: ["b"]).count, 2)
    expect("27-5 title", SessionControlText.onlyPinnedTitle(1), L("Only pinned (1)", "Nur angeheftete (1)"))
}

@MainActor func suite_round27_context() {
    // 6: what the session does now, for the message sheet.
    expect("27-6 command", SessionControlText.sheetContext(controlSession20("a", bash: "npm test")) ?? "nil", "Bash 4 min: npm test")
    expect("27-6 last step", SessionControlText.sheetContext(controlSession("w", state: "waiting", idleS: 900)) ?? "nil",
           L("last step 15 min ago", "letzter Schritt vor 15 min"))
    let asks = controlSession20("q", extra: #","asking":{"kind":"permission","since":1},"askingS":120"#)
    expect("27-6 question first", SessionControlText.sheetContext(asks) ?? "nil", L("Waits 2 min for your answer in its terminal", "Wartet seit 2 min auf deine Antwort im Terminal"))
}

@MainActor func suite_round27_hideended() {
    // 7: hidden ones stay out; another that ends shows.
    let a = controlSession20("a", state: "ended"), b = controlSession20("b", state: "ended")
    expect("27-7 hidden", SessionControlText.unhiddenEnded([a, b], hidden: ["a"]).map(\.session), ["b"])
    expect("27-7 none hidden", SessionControlText.unhiddenEnded([a, b], hidden: []).count, 2)
}

@MainActor func suite_round27_folderhelp() {
    // 8: the whole path as tooltip; only the folder in demo mode.
    expect("27-8 path", SessionControlText.folderHelp(controlSession20("a"), demo: false), "/w/shop")
    expect("27-8 demo", SessionControlText.folderHelp(controlSession20("a"), demo: true).contains("/"), false)
}
