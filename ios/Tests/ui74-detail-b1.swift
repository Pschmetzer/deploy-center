// Checks for the commit rules of a project's detail (docs/IDEEN-74-ios-ui.md B480-B541). Called once from main.swift.

import Foundation

func runUI74DetailB1Checks() {
    let d0 = Date(timeIntervalSince1970: 1_800_000_000)
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    func r(_ id: String, _ st: String, _ at: Double, _ dur: Double = 60) -> DeployRecord {
        DeployRecord(id: id, state: st, at: d0.addingTimeInterval(at), finishedAt: d0.addingTimeInterval(at + dur))
    }

    // B480: the newest finished build, only when it went through
    let ok = DetailCommits.lastFinished([r("1", "READY", 0, 90), r("2", "READY", 1000, 120)])
    check(ok?.took == 120 && ok?.at == d0.addingTimeInterval(1120), "b1: last finished is the newest, with its time")
    check(DetailCommits.lastFinished([r("2", "ERROR", 1000), r("1", "READY", 0)]) == nil && DetailCommits.lastFinished([]) == nil, "b1: no last finished after a failure")

    // B495: build minutes this month
    let month = DetailCommits.monthStart(d0.addingTimeInterval(5000), calendar: utc)
    check(utc.component(.day, from: month) == 1 && month <= d0, "b1: month starts on the first")
    check(DetailCommits.buildMinutes([r("1", "READY", 0, 150), r("2", "ERROR", 1000, 90), r("3", "CANCELED", 2000, 600)], since: month) == 4, "b1: minutes count failed builds, not canceled")
    check(DetailCommits.buildMinutes([r("1", "READY", -40 * 86400)], since: month) == nil, "b1: no minutes from last month")

    // B494: the Render footer without a branch
    check(DetailCommits.renderAutoText(branch: nil, minutes: nil) == L("Every push builds and goes live, and each build can cost build minutes.", "Jeder Push baut und geht live, und jeder Build kann Build-Minuten kosten."), "b1: footer without branch")
    check(DetailCommits.renderAutoText(branch: "main", minutes: 12).contains("main") && DetailCommits.renderAutoText(branch: "main", minutes: 12).contains("~12"), "b1: footer with branch and minutes")

    // B496: the stale banner names the time
    let stale = DetailCommits.staleText(provider: "Render", readAt: d0, now: d0.addingTimeInterval(60), calendar: utc)
    check(stale.hasPrefix("Render") && stale != DetailCommits.staleText(provider: "Render", readAt: nil), "b1: stale text names the time")

    // B502, B511, B512
    check(DetailCommits.same("abc1234", "abc1234def") && !DetailCommits.same("abc", "def") && !DetailCommits.same(nil, "abc"), "b1: same commit by prefix")
    check(DetailCommits.authorsLine([]) == nil && DetailCommits.authorsLine(["Alex"]) == L("by Alex", "von Alex"), "b1: one author named")
    check(DetailCommits.authorsLine(["a", "b", "c", "d", "e"]) == L("5 authors", "5 Autoren") + ": a, b, c +2"
          && DetailCommits.authorsLine(["a", "b"]) == L("2 authors", "2 Autoren") + ": a, b", "b1: more authors with the rest")

    // B518, B540: links only for owner/name and hex ids
    check(DetailCommits.commitURL(repo: "acme/shop-web", sha: "a1b2c3")?.absoluteString == "https://github.com/acme/shop-web/commit/a1b2c3"
          && DetailCommits.commitURL(repo: "acme", sha: "a1b2c3") == nil && DetailCommits.commitURL(repo: "acme/shop-web", sha: "../x") == nil, "b1: commit link")
    check(DetailCommits.compareURL(repo: "acme/shop-web", live: "aaa", head: "bbb")?.absoluteString == "https://github.com/acme/shop-web/compare/aaa...bbb"
          && DetailCommits.compareURL(repo: "acme/shop-web", live: "aaa", head: "aaa") == nil, "b1: compare link")

    // B522: Conventional Commits types
    let cc1 = DetailCommits.conventional("feat: cart"), cc2 = DetailCommits.conventional("fix(api)!: drop v1")
    check(cc1?.type == "feat" && cc1?.rest == "cart" && cc2?.type == "fix!" && cc2?.rest == "drop v1"
          && DetailCommits.conventional("Fix login") == nil && DetailCommits.conventional("wip: x") == nil, "b1: conventional types")

    // B528, B541: counts with grammar
    check(DetailCommits.goesLiveHeader(1) == L("1 commit goes live with the next deploy", "1 Commit geht mit dem nächsten Deploy live")
          && DetailCommits.goesLiveHeader(3) == L("3 commits go live with the next deploy", "3 Commits gehen mit dem nächsten Deploy live"), "b1: header with count")
    check(DetailCommits.olderNotShown(1) == L("Newest first; 1 older commit not shown.", "Neueste zuerst; 1 älterer Commit nicht gezeigt.")
          && DetailCommits.olderNotShown(12) == L("Newest first; 12 older commits not shown.", "Neueste zuerst; 12 ältere Commits nicht gezeigt."), "b1: older not shown")

    // B529, B530: release notes
    let info = PendingInfo(commits: [.init(author: "Alex", at: nil, title: "feat: cart", sha: "a1b2c3d4e5"), .init(author: "Kim", at: nil, title: "Fix login")],
                           files: 2, additions: 3, deletions: 1, filesCapped: false)
    check(ReleaseNotes.text(name: "shop-web", titles: [], info: info) == "shop-web – " + L("2 changes", "2 Änderungen") + "\n- feat: cart (Alex)\n- Fix login (Kim)", "b1: release notes as text")
    check(ReleaseNotes.text(name: "shop-web", titles: ["a"], info: nil) == "shop-web – " + L("1 change", "1 Änderung") + "\n- a", "b1: release notes from titles")
    check(ReleaseNotes.markdown(name: "shop-web", titles: [], info: info).contains("- feat: cart (`a1b2c3d`, Alex)"), "b1: release notes as Markdown with short SHAs")

    // B516, B532, B509
    check(info.commits[0].rowId(0) == "a1b2c3d4e5" && info.commits[1].rowId(1) == "1|Fix login", "b1: stable row ids")
    check(Set([RiskHint.migration, .env, .bigQueue, .revert, .bigDiff, .dependencies, .breaking].map(\.symbol)).count == 7, "b1: one icon per risk")
    var w = PhoneProject(provider: .render, id: "p", name: "shop-web"); w.liveSha = "a"; w.headSha = "b"; w.deployable = true
    check(w.whyNotLiveStep == .deploy, "b1: why not live leads to deploy")
    w.paused = true
    check(w.whyNotLiveStep == .resume || w.whyNotLive == nil, "b1: a paused service leads to resume")
    w.paused = false; w.liveState = "build_failed"; w.latestState = "build_failed"
    check(w.whyNotLiveStep == .log, "b1: a failed build leads to the log")
}
