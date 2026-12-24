import Foundation

@MainActor func suite_ideen33_c3() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // Speed mode's deploys: only "started" lines of kind deploy within the week.
    let journal = """
    {"at":1799999000,"kind":"deploy","text":"vercel/shop started -> https://shop.example.com"}
    {"at":1799999100,"kind":"deploy","text":"render/api started"}
    {"at":1799999200,"kind":"deploy","text":"vercel/web skipped: not started"}
    {"at":1798000000,"kind":"deploy","text":"vercel/old started"}
    {"at":1799999300,"kind":"info","text":"round done in 12 s: 1 merged"}
    """
    let entries = SpeedJournal.parse(Data(journal.utf8), limit: .max)
    let started = CostExtras.speedStarted(entries, now: now)
    expect("c3 speed started", started.map { $0.platform + "/" + $0.name }.sorted().joined(separator: ","), "render/api,vercel/shop")
    expect("c3 speed none, no line", CostExtras.speedText([], perBuild: { _ in 1 }, money: { "$\($0)" }) ?? "nil", "nil")
    expect("c3 speed cost", (CostExtras.speedText(started, perBuild: { _ in 0.5 }, money: { "$\($0)" }) ?? "").contains("$0.5"), true)
    expect("c3 speed round marker", PerfHistoryCharts.speedRounds(entries, from: now.addingTimeInterval(-3600)).count, 1)

    // Files since the last green deploy.
    let history = [
        JournalEntry(at: now.addingTimeInterval(-300), platform: "vercel", name: "shop", result: "live", seconds: nil, detail: nil, sha: "aaaaaaa1"),
        JournalEntry(at: now.addingTimeInterval(-200), platform: "vercel", name: "shop", result: "live", seconds: nil, detail: nil, sha: "bbbbbbb2"),
        JournalEntry(at: now.addingTimeInterval(-100), platform: "vercel", name: "shop", result: "failed", seconds: nil, detail: nil, sha: "ccccccc3"),
    ]
    expect("c3 last green", SinceGreen.lastGreen(history, name: "shop", repo: nil, head: "ccccccc3") ?? "nil", "bbbbbbb2")
    expect("c3 last green is not the head", SinceGreen.lastGreen(history, name: "shop", repo: nil, head: "bbbbbbb2") ?? "nil", "aaaaaaa1")
    expect("c3 no option as a commit", SinceGreen.isSha("--output=x"), false)
    let prompt = LogTools.claudePrompt(name: "shop", repo: nil, ref: nil, sha: nil, message: nil, log: "Error: x", files: ["src/a.ts"])
    expect("c3 prompt lists the files", prompt.contains("src/a.ts"), true)
    expect("c3 no files, no section", LogTools.filesBlock([]), "")

    // Models per session.
    let tail = """
    {"type":"assistant","message":{"model":"claude-opus-5-5"}}
    {"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-5-5"}}
    {"type":"user","message":{"content":"model"}}
    """
    expect("c3 model of the session", LocalSessionModels.model(inTail: tail) ?? "nil", "claude-opus-5-5")
    expect("c3 model name", LocalSessionModels.name("claude-sonnet-4-5-20250929"), "Sonnet 4.5")
    expect("c3 no model, no line", LocalSessionModels.line([:]) ?? "nil", "nil")

    expect("c3 archive preview counts the rest", (DesktopSessionsBadgeText.preview(["a", "b", "c"], limit: 2) ?? "").contains("+1"), true)
    expect("c3 pill stays short, the summary line needs the room", DesktopSessionsBadgeText.pill(done: 26, archived: 0), L("Claude: 26 done", "Claude: 26 fertig"))
    expect("c3 pill shows stopped when nothing is done", DesktopSessionsBadgeText.pill(done: 0, archived: 0, stopped: 2).contains("2"), true)
    expect("c3 poll stamp age", PollStamp.text(now.addingTimeInterval(-360), now: now).contains("6 "), true)
}
