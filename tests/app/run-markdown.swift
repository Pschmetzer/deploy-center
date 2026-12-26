// Run summary as Markdown (RunMarkdown.swift), deploy history of one project (DeployHistory.swift), pre-check (Preflight.swift).
import Foundation

func suite_run_markdown() {
    let md = RunMarkdown.make([
        .init(name: "shop", outcome: .live, seconds: 125, commit: "fix: cart | total"),
        .init(name: "api", outcome: .failed, seconds: nil, commit: "feat: x\nmore"),
        .init(name: "web", outcome: .skipped, seconds: nil, commit: ""),
    ])
    expect("run markdown: head counts", md.hasPrefix(L("# Deploy run: 1 live, 1 failed, 1 skipped", "# Deploy-Lauf: 1 live, 1 fehlgeschlagen, 1 übersprungen")), true)
    expect("run markdown: duration and commit, pipe escaped", md.contains("- **shop** · 2:05 – fix: cart \\| total"), true)
    expect("run markdown: line break flattened", md.contains("– feat: x more"), true)
    expect("run markdown: empty group left out", RunMarkdown.make([.init(name: "a", outcome: .live, seconds: nil, commit: "")]).contains("##" + " " + L("Failed", "Fehlgeschlagen")), false)
    let e = JournalEntry(platform: "vercel", name: "shop", result: "preview", seconds: 1, detail: nil)
    expect("run markdown: a preview is no outcome", RunMarkdown.row(e) == nil, true)
    expect("run markdown: live entry", RunMarkdown.row(JournalEntry(platform: "vercel", name: "shop", result: "live", seconds: 3, detail: nil), commit: "c")?.outcome == .live, true)
}

@MainActor func suite_deploy_history() {
    func e(_ n: String, _ p: String, _ r: String, _ s: Double?, _ sha: String?, _ t: Double) -> JournalEntry {
        JournalEntry(at: Date(timeIntervalSince1970: t), platform: p, name: n, result: r, seconds: s, detail: nil, sha: sha)
    }
    let list = [e("shop", "vercel", "live", 125, "a1b2c3d4e5", 1), e("api", "vercel", "live", 5, nil, 2), e("shop", "Vercel", "failed", nil, nil, 3), e("shop", "render", "live", 9, nil, 4)]
    let h = DeployHistory.entries(name: "shop", platform: "vercel", in: list)
    expect("deploy history: newest first, own project and platform only", h.map(\.result), ["failed", "live"])
    expect("deploy history: limit", DeployHistory.entries(name: "shop", platform: "vercel", in: list, limit: 1).count, 1)
    expect("deploy history: line with duration and short commit", DeployHistory.line(list[0]), L("live", "live") + " · 2:05 · a1b2c3d")
    expect("deploy history: line of a failure", DeployHistory.line(list[2]), L("failed", "fehlgeschlagen"))
    expect("deploy history: unknown result as written", DeployHistory.resultText("odd"), "odd")

    expect("preflight: http address", Preflight.url(" https://staging.example.com/health ") != nil, true)
    expect("preflight: no file scheme", Preflight.url("file:///etc/passwd") == nil, true)
    expect("preflight: no credentials in the address", Preflight.url("https://u:p@example.com/") == nil, true)
    expect("preflight: 200 passes", Preflight.result(status: 200) == .ok, true)
    expect("preflight: 503 fails", Preflight.result(status: 503) == .status(503), true)
    expect("preflight: no answer", Preflight.result(status: nil) == .unreachable, true)
    expect("preflight: ok has no note", Preflight.note(.ok, address: "x"), "")
    let own = ["vercel/acme-shop": "https://shop.example.com/health", "vercel/acme-docs": "not an address"]
    expect("preflight: a project's own address wins", Preflight.address(for: "vercel/acme-shop", own: own, global: "https://staging.example.com/") ?? "-", "https://shop.example.com/health")
    expect("preflight: else the one for all", Preflight.address(for: "vercel/acme-docs", own: own, global: " https://staging.example.com/ ") ?? "-", "https://staging.example.com/")
    expect("preflight: nothing set, nothing asked", Preflight.address(for: "vercel/other", own: own, global: "") == nil, true)
    var notes: String?
    Task { @MainActor in notes = await Preflight.notes(["https://a.example.com/", "https://b.example.com/", "https://a.example.com/"]) { $0.contains("//a.") ? .status(503) : .ok } }
    let until = Date().addingTimeInterval(5)
    while notes == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    expect("preflight: one note per failed address", (notes ?? "").components(separatedBy: "a.example.com").count - 1, 1)
    expect("preflight: none for a passed one", (notes ?? "b.example").contains("b.example"), false)
}
