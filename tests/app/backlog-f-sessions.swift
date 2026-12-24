// Backlog F, sessions and Claude: the pure parts of the changes.

import Foundation

@MainActor func suite_backlog_f_sessions() {
    // Stop on a waiting session says that it is not read yet.
    expect("f stop: working", SessionControlText.stopDone(controlSession(state: "working")),
           L("shop was asked to stop and report.", "shop soll anhalten und berichten."))
    expect("f stop: waiting says so", SessionControlText.stopDone(controlSession(state: "waiting")).contains(L("waiting for input", "wartet auf eine Eingabe")), true)
    // A message or stop for a waiting session is queued, not delivered: say when it is read.
    expect("f send: working", SessionControlText.sentDone(controlSession(state: "working")),
           L("Message sent to shop; it arrives at the next step.", "Nachricht an shop gesendet; sie kommt beim nächsten Schritt an."))
    expect("f send: waiting says so", SessionControlText.sentDone(controlSession(state: "waiting")),
           L("Queued for shop. ", "Für shop vorgemerkt. ") + SessionControlText.waitingNote)
    expect("f send: waiting badge", SessionControlText.pendingHelp(controlSession(state: "waiting")), SessionControlText.waitingNote)
    expect("f stop question: waiting takes no step", SessionControlText.stopQuestion(controlSession(state: "waiting")).info.contains(L("takes no step", "keinen Schritt")), true)
    expect("f hint: jq", SessionControlText.failedHint("jq: command not found").contains("brew install jq"), true)
    expect("f hint: other", SessionControlText.failedHint("boom").contains("deploys doctor"), true)
    let q = SessionControlText.stopAllQuestion([controlSession("a", bash: "npm test", stuck: true), controlSession("b", stuck: true)])
    expect("f stop all: says what runs", q?.info.contains("npm test") ?? false, true)

    // Autoship: what jq does not know blocks, what it reads differently warns.
    var a = AutoshipConfig()
    a.patterns = ["^docs:", #"\\h"#, #"a\(?w\)"#]
    expect("f autoship: plain patterns pass", a.problem == nil && a.warning == nil, true)
    a.patterns = ["(?w)docs"]
    expect("f autoship: (?w) is refused", a.problem != nil, true)
    a.patterns = [#"docs\h+x"#]
    expect("f autoship: \\h warns", a.problem == nil && a.warning != nil, true)

    // The check's JSON lines become one row per project; other text is dropped.
    let dry = "note\n" + #"{"project":"vercel/shop","dryRun":true,"deploy":true,"code":"deploy","detail":"","reason":"2 commits match"}"# + "\n"
        + #"{"project":"render/api","dryRun":true,"deploy":false,"code":"quiet","detail":"4","reason":"too fresh"}"#
    expect("autoship dry rows: two projects", AutoshipDryRow.parse(dry).map(\.project), ["vercel/shop", "render/api"])
    expect("autoship dry rows: would deploy", AutoshipDryRow.parse(dry).map(\.deploy), [true, false])

    // Rules: a kept decimal is a condition; the number shows the order.
    let kept = RulesConfig.parse(Data(#"{"rules":[{"name":"r","when":{"minAgeDays":1.5},"then":"deploy"},{"name":"s","then":"hold"}]}"#.utf8))
    expect("f rules: decimal age is a condition", kept.problem == nil, true)
    expect("f rules: numbered", RulesConfig.numbered(kept.rules[1], in: kept.rules), "2. s")

    // Backups older than a week go, only when an age is given.
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("dc-f-\(UUID().uuidString)")
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("c.json").path
    fm.createFile(atPath: file + ".bak-20200101-000000", contents: Data(), attributes: [.modificationDate: Date(timeIntervalSinceNow: -8 * 86_400)])
    fm.createFile(atPath: file + ".bak-20200102-000000", contents: Data())
    ClaudeFiles.pruneBackups(of: file, keep: 3, maxAge: 7 * 86_400)
    expect("f backups: the old one goes", (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [], ["c.json.bak-20200102-000000"])
    // A write dates the backup now, so a config last changed long ago keeps its fresh copy.
    fm.createFile(atPath: file, contents: Data("{}".utf8), attributes: [.modificationDate: Date(timeIntervalSinceNow: -30 * 86_400)])
    let bak = try? ClaudeFiles.write(Data("{\"a\":1}".utf8), to: file)
    expect("f backups: the new one stays", bak.map { fm.fileExists(atPath: $0) } ?? false, true)
    try? fm.removeItem(at: dir)

    // Node from a version manager: the newest first, by number.
    let home = fm.temporaryDirectory.appendingPathComponent("dc-home-\(UUID().uuidString)").path
    for v in ["v9.0.0", "v20.1.0", "v18.2.0"] { try? fm.createDirectory(atPath: "\(home)/.nvm/versions/node/\(v)/bin", withIntermediateDirectories: true) }
    expect("f node: newest first", ClaudeEnv.versionedNodes(home: home).map { $0.replacingOccurrences(of: home + "/.nvm/versions/node/", with: "") },
           ["v20.1.0/bin/node", "v18.2.0/bin/node", "v9.0.0/bin/node"])
    try? fm.removeItem(atPath: home)

    let many = (1...14).map { DesktopSessionsSnapshot.Candidate(account: "acc", title: "t\($0)", folder: "/w/shop", live: true, pids: []) }
    expect("f close list: at most 12 names and the rest line", DesktopSessionsText.closeList(many).split(separator: "\n").count, 13)
    expect("f close list: the rest is counted",DesktopSessionsText.closeList(many).hasSuffix(L("… and 2 more", "… und 2 weitere")), true)
}
