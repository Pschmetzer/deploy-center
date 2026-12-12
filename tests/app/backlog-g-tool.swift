// Backlog G: the script calls (Tool.swift) and the widgets' snapshot (shared/DeploySnapshot.swift).
import Foundation

@MainActor func suite_backlog_g_tool() {
    expect("PATH: each folder once, first wins", Tool.deduped("/a:/b::/a:/c:/b"), "/a:/b:/c")

    let env = Tool.execEnvironment(["PATH": "/bin", "DOCKER_HOST": "unix:///x", "DC_TEST_SECRET": "s", "GITHUB_TOKEN": "t"])
    expect("exec env: path and docker stay, secrets go", env.keys.sorted(), ["DOCKER_HOST", "PATH"])
    setenv("DC_TEST_SECRET", "made-up", 1)
    let printed = waitFor { String(decoding: await Tool.exec("/usr/bin/env", [], timeout: 10).out, as: UTF8.self) }
    unsetenv("DC_TEST_SECRET")
    expect("exec without env: not the app's whole environment", printed.contains("PATH=") && !printed.contains("DC_TEST_SECRET"), true)

    typealias P = DeploySnapshot.Project
    let now = Date(timeIntervalSince1970: 1_000_000)
    func row(_ name: String, _ status: P.Status, commits: Int, hoursAgo: Double) -> P {
        P(name: name, platform: "Vercel", status: status, commits: commits, prs: 0, since: now.addingTimeInterval(-hoursAgo * 3600), message: nil)
    }
    func snap(_ rows: [P], failed: Int) -> DeploySnapshot {
        DeploySnapshot(at: now, demo: false, waitingProjects: 0, waitingCommits: 0, waitingPRs: 0, building: 0, failed: failed, saving: nil, projects: rows)
    }

    // More projects than the ten rows: the commits come from the platform split.
    let all = (0..<12).map { row("p\($0)", .waiting, commits: 2, hoursAgo: 1) }
    var big = snap(Array(all.prefix(10)), failed: 0)
    big.byPlatform = DeploySnapshot.platformCounts(all)
    expect("filtered: commits of every project", big.filtered(platform: "Vercel", onlyFailed: false).waitingCommits, 24)

    // A snapshot as version 1 wrote it, without the newer fields.
    let old = #"{"at":"2026-01-01T10:00:00Z","building":0,"byPlatform":[{"building":0,"failed":0,"platform":"Vercel","prs":1,"waiting":1}],"demo":false,"failed":0,"projects":[{"commits":3,"name":"Atlas-214","platform":"Vercel","prs":1,"status":"waiting"}],"today":{"attention":[{"detail":"d","kind":"failed","title":"t"}],"attentionTotal":1,"day":"2026-01-01T00:00:00Z"},"version":1,"waitingCommits":3,"waitingPRs":1,"waitingProjects":1}"#
    let decoded = try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: Data(old.utf8))
    expect("golden v1: still decodes", decoded?.projects.first?.name ?? "nil", "Atlas-214")
    expect("golden v1: commits from the rows", decoded?.filtered(platform: "Vercel", onlyFailed: false).waitingCommits ?? -1, 3)

    expect("relevance: a fresh failure", snap([row("a", .failed, commits: 1, hoursAgo: 1)], failed: 1).relevanceScore(at: now) ?? -1, 10.0)
    expect("relevance: an old failure", snap([row("a", .failed, commits: 1, hoursAgo: 72)], failed: 1).relevanceScore(at: now) ?? -1, 4.0)
    expect("relevance: an old failure does not hide a long build",
           snap([row("a", .failed, commits: 1, hoursAgo: 72), row("b", .building, commits: 1, hoursAgo: 1)], failed: 1).relevanceScore(at: now) ?? -1, 6.0)

    typealias I = DeploySnapshot.Today.Item
    let twins = DeploySnapshot.Today.sorted([I(kind: .conflict, title: "a", detail: "b"), I(kind: .conflict, title: "a", detail: "b")])
    expect("today: two equal entries keep apart ids", Set(twins.map(\.id)).count, 2)
}
