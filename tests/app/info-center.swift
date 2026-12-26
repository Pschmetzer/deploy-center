// The Info Center (InfoCenter.swift, CodexFixAll.swift): what counts as fixable and urgent, and the line on a run.
import Foundation

@MainActor func suite_info_center() {
    func repo(_ extra: String, findings: Int = 2, pending: String = "[]") -> Overview.Repo {
        let f = Array(repeating: #"{"severity":"high","file":"a.js","line":1,"title":"t","detail":"d"}"#, count: findings).joined(separator: ",")
        let json = #"{"name":"shop","codex":{"at":"x","findings":[\#(f)],"pending":\#(pending)}\#(extra)}"#
        return try! JSONDecoder().decode(Overview.Repo.self, from: Data(json.utf8))
    }
    expect("info center: open findings are fixable", repo(#","repo":"acme/shop""#).fixable, 2)
    expect("info center: push access unknown counts", repo(#","repo":"acme/shop","push":null"#).fixable, 2)
    expect("info center: no push access, nothing to fix", repo(#","repo":"acme/shop","push":false"#).fixable, 0)
    expect("info center: no GitHub origin, nothing to fix", repo("").fixable, 0)
    expect("info center: an open fix PR comes first", repo(#","repo":"acme/shop""#, pending: #"[{"title":"x","pr":"https://github.com/acme/shop/pull/1"}]"#).fixable, 0)
    let night = repo(#","repo":"acme/shop","nightly":{"newFindings":3}"#, findings: 0)
    expect("info center: urgent says why", "\(night.urgent) \(night.reasons.count) \(night.reasons.first?.hasPrefix("3 ") ?? false)", "true 1 true")
    expect("info center: a clean tool is named", OverviewCheckDetails.verdict("clean", nil) != nil && OverviewCheckDetails.verdict("found", nil) == nil, true)

    let run = #"{"running":true,"scan":{"repo":"blog","done":11,"total":57},"run":{"step":"scan"}}"#
    let s = try! JSONDecoder().decode(CodexFixAllStatus.self, from: Data(run.utf8))
    let line = s.line(hideNames: false) ?? ""
    expect("info center: the scan says which repo", line.contains("blog") && line.contains("12") && line.contains("57"), true)
    expect("info center: progress of the scan", s.fraction.map { Int($0 * 100) } ?? -1, 19)
    expect("codex settings: a scan started elsewhere says how far it is", CodexScanText.progress(s.scan, hideNames: false),
           L("Codex is reading blog – repo 12 of 57", "Codex liest blog – Repo 12 von 57"))
    expect("codex settings: hidden names stay hidden", CodexScanText.progress(s.scan, hideNames: true).contains("blog"), false)
    expect("codex settings: before the first repo", CodexScanText.progress(nil, hideNames: false),
           L("Codex is reading … a few minutes per repo.", "Codex liest … ein paar Minuten je Repo."))
    let doubt = try! JSONDecoder().decode(Overview.Repo.self, from: Data(#"{"repo":"a/b","codex":{"at":"x","findings":[{"severity":"high","confirmed":false}]}}"#.utf8))
    expect("info center: a finding Claude doubts does not alarm", doubt.urgent, false)
    let open = try! JSONDecoder().decode(Overview.Repo.self, from: Data(#"{"repo":"a/pub","private":false,"codex":{"at":"x"},"leaks":{"open":3,"inHead":2,"example":0}}"#.utf8))
    expect("info center: secrets in a public repo are urgent", open.reasons.count, 1)
    let sel = InfoText.selection(["a", "b", "gone"], shown: ["a", "c", nil], all: ["a", "b", "c"])
    expect("info center: bulk actions take only shown picks", sel.shown.sorted(), ["a"])
    expect("info center: the filtered picks are counted", sel.hidden, 1)
    expect("info center: grades", [doubt, open].map { InfoText.grade($0) ?? "-" }.joined(), "AC")
    expect("info center: search finds a title", Overview.filtered([repo(#","repo":"acme/shop""#)], search: "a.js", filter: .all).count, 1)
    expect("info center: repos without push access go last", InfoText.sorted([repo(#","repo":"z/z","push":false"#), repo(#","repo":"a/a""#)], by: .urgency).first?.id ?? "", "a/a")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 1_767_268_800)   // 2026-01-01 12:00 UTC
    let at = InfoText.resumeAt("You've hit your usage limit … or try again at 7:05 PM.", now: noon, calendar: cal)
    expect("info center: when Codex goes on", at.map { Int($0.timeIntervalSince(noon) / 60) } ?? -1, 425)
    expect("info center: no time, no offer", InfoText.resumeAt("not signed in", now: noon, calendar: cal) == nil, true)
    expect("info center: a link to a finding", DeepLink.info(URL(string: "deploycenter://info?finding=01234567890123")!)?.finding ?? "", "01234567890123")
    expect("info center: anything else is no id", DeepLink.info(URL(string: "deploycenter://info?finding=--all")!)?.finding == nil, true)
    expect("info center: demo mode hides the name", s.line(hideNames: true)?.contains("blog") ?? true, false)
    // The wait belongs to the app, not to the open window.
    let due = Date().addingTimeInterval(3600)
    CodexResume.shared.schedule(due)
    expect("info center: going on later is kept app-wide", CodexResume.shared.at == due, true)
    CodexResume.shared.cancel()
    expect("info center: cancelled", CodexResume.shared.at == nil, true)

    // A long scan leaves the other buttons alone, and it can be stopped.
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    let actions = InfoActions()
    Tool.testRunner = { args in
        if args == ["codex", "--no-notify"] { try await Task.sleep(nanoseconds: 60_000_000_000) }
        return Data("saved".utf8)
    }
    actions.run("scan", ["codex", "--no-notify"], timeout: 6 * 3600)
    actions.run("scan again", ["codex", "--no-notify"], timeout: 6 * 3600)
    expect("info actions: the same command runs once", actions.jobs.map(\.what), ["scan"])
    expect("info actions: a long run can be stopped", actions.jobs.first?.cancellable == true, true)
    actions.run("saving", ["codex", "mark", "a,b", "accepted"])
    expect("info actions: marking goes on beside the scan", actions.jobs.count, 2)
    expect("info actions: no second verdict for a finding being saved", actions.marking("b") && !actions.marking("c"), true)
    spin { actions.jobs.count == 1 }
    expect("info actions: the mark is done, the scan still runs", actions.jobs.map(\.what), ["scan"])
    if let job = actions.jobs.first { actions.cancel(job.id) }
    spin { actions.jobs.isEmpty }
    expect("info actions: stopped, and no error", actions.jobs.isEmpty && !actions.failed, true)
    Tool.testRunner = nil
}
