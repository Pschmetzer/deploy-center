// A read that failed is never shown as "nothing there": the project sheet, the deploy history, the Trash list.
import Foundation

func suite_failed_reads() {
    let json = #"{"commits":[],"files":0,"additions":0,"deletions":0,"risky":[],"onlyBots":false,"open":[],"compareError":null,"openError":"HTTP 502"}"#
    let d = try? JSONDecoder().decode(Details.self, from: Data(json.utf8))
    expect("details: a failed pull request read is told", d?.openError ?? "", "HTTP 502")
    expect("details: such an answer is not complete", d?.complete ?? true, false)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("journal-bad-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    try? (Data("good\nbad ".utf8) + Data([0xC3, 0x0A]) + Data("last\n".utf8)).write(to: file)
    expect("journal: one bad byte keeps the other lines", Journal.text(of: file)?.split(separator: "\n").count ?? 0, 3)

    var e = JournalEntry(platform: "vercel", name: "a", result: "failed", seconds: 1, detail: "https://user:hunter2secret@host.example/x.git")
    e.by = "sam"; e.source = "mcp"
    let m = Journal.masked(e)
    expect("journal: masking keeps who started it", (m.by ?? "") + " " + (m.source ?? ""), "sam mcp")

    let t = Date()
    let trash = DiskRules.trashView([DiskRules.TrashItem(name: "small", kb: 5, modified: t), DiskRules.TrashItem(name: "unmeasured", kb: nil, modified: t)], now: t)
    expect("trash: an unmeasured item is not sorted as empty", trash.biggest.map(\.name).joined(separator: ","), "unmeasured,small")
}
