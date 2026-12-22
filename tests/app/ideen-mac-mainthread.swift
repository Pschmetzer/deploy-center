// App tests: work moved off the main thread (AppQuit, Journal, ClaudeAI). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_mac_mainthread() {
    // The app's helpers are found with libproc, no `ps`: a child of this process under the given folder.
    let sleeper = Process(); sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep"); sleeper.arguments = ["30"]
    try! sleeper.run()
    defer { sleeper.terminate() }
    let pid = sleeper.processIdentifier
    expect("family: a child in the bundle", QuitApps.family(of: getpid(), bundle: URL(fileURLWithPath: "/bin"))[pid] != nil, true)
    expect("family: not one outside it", QuitApps.family(of: getpid(), bundle: URL(fileURLWithPath: "/bi"))[pid] != nil, false)
    expect("family: not another app's", QuitApps.family(of: pid, bundle: URL(fileURLWithPath: "/bin"))[pid] != nil, false)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("lines-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    try! Data("a\nb\n".utf8).write(to: file)
    expect("journal: lines of the whole file", Journal.newlines(in: file, from: 0) ?? -1, 2)
    expect("journal: only what was appended", Journal.newlines(in: file, from: 2) ?? -1, 1)
    expect("journal: nothing appended", Journal.newlines(in: file, from: 4) ?? -1, 0)
    expect("journal: a shorter file is counted whole", Journal.newlines(in: file, from: 9) == nil, true)

    var e = JournalEntry(at: Date(), platform: "vercel", name: "Atlas-214", result: "ok", seconds: 1, detail: nil, sha: nil, deployId: nil)
    e.note = "token ghp_abcdefghijklmnopqrstuvwxyz0123456789"
    expect("journal: the note is masked too", Journal.masked(e).note?.contains("ghp_abcdef") ?? true, false)

    var asked = 0, answers: [Bool] = []
    ClaudeAI.forgetKeyCheck()
    for _ in 0..<3 { Task { @MainActor in answers.append(await ClaudeAI.hasKey { asked += 1; return true }) } }
    let until = Date().addingTimeInterval(5)
    while answers.count < 3 && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    expect("claude key: three menus ask once", "\(asked) \(answers.count)", "1 3")
    ClaudeAI.forgetKeyCheck()
}
