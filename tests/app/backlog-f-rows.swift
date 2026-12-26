// App tests: backlog F, rows and details. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_backlog_f_rows() {
    // Numbers a broken script could send must not crash the decoder.
    let odd = try? JSONDecoder().decode(VercelProject.self, from: Data(
        #"{"name":"shop","pendingCommits":"nan","pendingPRs":3.5,"openPRs":1e300,"openBots":"inf"}"#.utf8))
    expect("absurd counts are unknown", "\(odd?.pendingCommits == nil) \(odd?.openPRs == nil) \(odd?.openBots == nil)", "true true true")
    expect("a fraction is cut as before", odd?.pendingPRs ?? -1, 3)
    expect("absurd time is unknown", date(1e300) == nil, true)

    // One rule for "failed": the row and the widget agree.
    for s in ["ready", "live", "canceled", "error", "build_failed", "update_failed", "pre_deploy_failed"] {
        for p in Platform.allCases {
            var i = item(p, changed: false); i.lastState = s; i.lastAt = Date(timeIntervalSince1970: 1_800_000_000)
            expect("failed rule \(p.cli) \(s)", Row.keyFigure(i) == .failed, i.anyFailure)
        }
    }

    // Hosts.
    expect("self-managed GitLab with a dot", GitHost(repo: "gitlab.example.org/group/x"), GitHost.gitlab(host: "gitlab.example.org"))
    expect("self-managed GitLab without a dot", GitHost(repo: "intern/group/x"), GitHost.gitlab(host: "intern"))
    expect("www.github.com is GitHub", GitHost.web("www.github.com/me/app"), "https://github.com/me/app")

    // Days waiting, from a week on.
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var old = item(changed: true); old.oldestPendingAt = now.addingTimeInterval(-9 * 86400)
    expect("nine days", Row.waitingDays(old, now: now) ?? -1, 9)
    old.oldestPendingAt = now.addingTimeInterval(-6 * 86400)
    expect("under a week says nothing", Row.waitingDays(old, now: now) == nil, true)

    // A Mac clock a few minutes behind the platform still shows the error.
    var failed = failedItem(); failed.lastAt = now
    let skewed = JournalEntry(at: now.addingTimeInterval(-200), platform: "Vercel", name: "app", result: "failed", seconds: nil, detail: "boom")
    expect("earlier error despite clock skew", Row.earlierError(failed, skewed) ?? "nil", "boom")

    // The waiting words.
    expect("rewritten branch", Row.waitingText(item(changed: true, rewritten: true)),
           L("New changes (branch was rewritten)", "Neue Änderungen (Branch wurde umgeschrieben)"))
    expect("one commit", Row.waitingText(item(changed: true, commits: 1)), L("1 commit waiting", "1 Commit wartet"))
    expect("partial PR count", Row.waitingText(item(changed: true, commits: 2, prs: 1, partial: true)),
           L("2 commits, at least 1 PR waiting", "2 Commits, mindestens 1 PR wartet"))

    // Shared changes in the details: same repo, branch and live commit.
    var other = item(.render, changed: true); other.lastSha = "zzz"
    let mine = item(changed: true)
    var second = Item(id: "web", name: "web", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    second.repo = "Me/App.git"; second.ref = "main"; second.changed = true; second.lastSha = "a"
    expect("shared with", ProjectDetail.sharedWith(mine, [mine, second, other]), ["web"])

    // The cache keeps an old answer for showing at once.
    expect("no answer yet", DetailsCache.stale("backlog-f|none") == nil, true)

    // A click on a row only marks it; ticked-along rows are named.
    expect("row click: marks only", Row.clickTicks(shift: false, active: false, readOnly: false), false)
    expect("row click: shift ticks the range", Row.clickTicks(shift: true, active: false, readOnly: false), true)
    expect("row click: never while building or observing", [Row.clickTicks(shift: true, active: true, readOnly: false), Row.clickTicks(shift: true, active: false, readOnly: true)], [false, false])
    expect("ticked along: names them", HeaderRules.tickedAlong(["web", "api"]), L("Also ticked, same commits: web, api", "Mit angehakt, gleiche Commits: web, api"))
}
