// Tests for the ideas of round 31 (docs/IDEEN-31-app.md), sessions window and main list.

import Foundation

@MainActor func suite_round31_tokens() {
    // 1: is:heavy and is:unread.
    let heavy = controlSession20("h", extra: #","cpu":250"#), unread = controlSession20("u", pending: true), calm = controlSession20("c")
    expect("31-1 is:heavy", [heavy, unread, calm].filter { SessionControlText.matches($0, "is:heavy") }.map(\.session), ["h"])
    expect("31-1 is:unread", [heavy, unread, calm].filter { SessionControlText.matches($0, "is:unread") }.map(\.session), ["u"])
}

@MainActor func suite_round31_stale() {
    // 2: unread for 10 minutes.
    let fresh = controlSession20("f", pending: true, extra: #","pendingS":120"#), old = controlSession20("o", pending: true, extra: #","pendingS":720"#)
    expect("31-2 fresh", SessionControlText.pendingStale(fresh), false)
    expect("31-2 old", SessionControlText.pendingStale(old), true)
    expect("31-2 help", SessionControlText.pendingHelp(old), L("Unread for over 10 minutes: the session takes no step. It reads the message at its next one.",
                                                                "Seit über 10 Minuten ungelesen: die Sitzung macht keinen Schritt. Sie liest die Nachricht beim nächsten."))
}

@MainActor func suite_round31_template() {
    // 3: a new own template, once, one line, no secrets.
    expect("31-3 first", SessionControlText.addingTemplate("  Run the linter  ", custom: "") ?? "nil", "Run the linter")
    expect("31-3 appended", SessionControlText.addingTemplate("Run the linter", custom: "Pull main\n") ?? "nil", "Pull main\nRun the linter")
    expect("31-3 once", SessionControlText.addingTemplate("Pull main", custom: "Pull main") ?? "nil", "nil")
    expect("31-3 fixed one", SessionControlText.addingTemplate(SessionControlText.templates[0], custom: "") ?? "nil", "nil")
    expect("31-3 two lines", SessionControlText.addingTemplate("a\nb", custom: "") ?? "nil", "nil")
    expect("31-3 secret", SessionControlText.addingTemplate("ghp_abcdefghijklmnopqrstuvwxyz0123", custom: "") ?? "nil", "nil")
    let ten = (1...10).map { "Own \($0)" }.joined(separator: "\n")
    expect("31-3 full", SessionControlText.addingTemplate("Eleven", custom: ten) ?? "nil", "nil")
}

@MainActor func suite_round31_report() {
    // 4: the own name after the folder; not in demo mode.
    let a = controlSession("a", state: "working")
    let r = SessionControlText.report([a], labels: ["a": "Login rework"], demo: false).components(separatedBy: "\n")
    expect("31-4 named", r[1].hasPrefix("- **shop** \"Login rework\" · "), true)
    expect("31-4 demo", SessionControlText.report([a], labels: ["a": "Login rework"], demo: true).contains("Login rework"), false)
}

@MainActor func suite_round31_endedpath() {
    // 5: an ended session's folder path, as for a running one; not in demo mode.
    let e = controlSession("e", state: "ended")
    expect("31-5 path", SessionControlText.copyablePath(e, demo: false) ?? "nil", "/w/shop")
    expect("31-5 demo", SessionControlText.copyablePath(e, demo: true) ?? "nil", "nil")
}

@MainActor func suite_round31_muteall() {
    // 6: running, not muted ones; the question says how many.
    let a = controlSession("a"), b = controlSession("b"), e = controlSession("e", state: "ended")
    expect("31-6 count", SessionControlText.unmutedCount([a, b, e], muted: ["a"]), 1)
    expect("31-6 question", SessionControlText.muteAllQuestion(2), L("Mute all 2 running sessions?", "Alle 2 laufenden Sitzungen stumm schalten?"))
}

@MainActor func suite_round31_folders() {
    // 7: each path once, running ones only; nil in demo mode.
    let a = controlSession("a"), b = controlSession("b"), e = controlSession("e", state: "ended")
    expect("31-7 once", SessionControlText.folderPaths([a, b, e], demo: false) ?? "nil", "/w/shop")
    expect("31-7 demo", SessionControlText.folderPaths([a], demo: true) ?? "nil", "nil")
    expect("31-7 none", SessionControlText.folderPaths([e], demo: false) ?? "nil", "nil")
}

@MainActor func suite_round31_long() {
    // 8: over eight hours since the start.
    let now = Int(Date().timeIntervalSince1970)
    let long = controlSession20("l", extra: ",\"startedAt\":\(now - 9 * 3600)"), short = controlSession20("s", extra: ",\"startedAt\":\(now - 600)")
    expect("31-8 is:long", [long, short, controlSession20("n")].filter { SessionControlText.matches($0, "is:long") }.map(\.session), ["l"])
}

@MainActor func suite_round31_notekey() {
    // 9: the note, trimmed; none without one or in demo mode.
    expect("31-9 note", ListKeys.noteCopy(" Wait for the launch \n", demo: false) ?? "nil", "Wait for the launch")
    expect("31-9 none", ListKeys.noteCopy(nil, demo: false) ?? "nil", "nil")
    expect("31-9 demo", ListKeys.noteCopy("x", demo: true) ?? "nil", "nil")
    expect("31-9 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘J" }.count, 1)
}

@MainActor func suite_round31_namekey() {
    // 10: the name (the helpers' rows are called "app"), and the toast.
    expect("31-10 name", ListKeys.nameCopy(item(.vercel), demo: false), "app")
    expect("31-10 toast", ListKeys.nameToast("app"), L("Copied: app", "Kopiert: app"))
    expect("31-10 listed once", ShortcutCatalog.groups.flatMap(\.entries).filter { $0.keys == "⌥⌘Y" }.count, 1)
}

@MainActor func suite_neu193_markdowntable() {
    let t = ListKeys.markdownTable([item(.vercel)], demo: false)
    let lines = t.components(separatedBy: "\n")
    expect("193 rows", lines.count, 3)
    expect("193 header cols", lines[0].components(separatedBy: " | ").count, 5)
    expect("193 name", lines[2].hasPrefix("| app | Vercel | "), true)
    expect("193 empty", ListKeys.markdownTable([], demo: false).components(separatedBy: "\n").count, 2)
}

@MainActor func suite_neu183_livebody() {
    expect("183 plain", Store.liveBody("Vercel", slowdown: nil), "Vercel")
    expect("183 slow", Store.liveBody("Vercel", slowdown: (last: 8, usual: 3)), "Vercel · " + L("Build 8 min (usually 3 min)", "Build 8 Min (sonst 3 Min)"))
}

@MainActor func suite_neu196_mailurl() {
    let u = WeekDigest.mailURL(markdown: "a & b + c\n| x |")
    expect("196 scheme", u?.scheme ?? "", "mailto")
    expect("196 encoded", u?.absoluteString.contains("body=a%20%26%20b%20%2B%20c%0A%7C%20x%20%7C") ?? false, true)
    expect("196 cut", (WeekDigest.mailURL(markdown: String(repeating: "x", count: 5000))?.absoluteString.count ?? 99999) < 2400, true)
}
