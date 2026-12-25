// Round r9e: roadmap leftovers. All names and keys are made up; nothing real is called.

import Foundation

@MainActor func suite_r9e() {
    r9eCSV()
    expect("r9e markdown: a heading is bold, a number sign in text stays",
           MarkdownText.lines("## Cause\n#12 is fixed\n- one"), "**Cause**\n#12 is fixed\n• one")
    let hits = [LogGroups.Hit(project: "shop", line: 3, text: "a"), LogGroups.Hit(project: "docs", line: 9, text: "b")]
    expect("r9e logs: the hits as a block", LogGroups.block(hits), "shop:3: a\ndocs:9: b")
    let g = LogGroups.Group(signature: "x", sample: "error: x", projects: ["shop", "docs"])
    let prompt = LogGroups.prompt(g, logs: [("docs", "error: out of disk")])
    expect("r9e logs: the group's prompt names both and carries a log",
           prompt.contains("shop, docs") && prompt.contains("out of disk"), true)
    // WCAG contrast of a white letter on each tile.
    let low = LogoDecode.tiles.filter { c in
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 1.05 / (0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) + 0.05) < 4.5
    }
    expect("r9e logos: every letter tile carries white text", low.count, 0)
    expect("r9e autofix: ids and tokens in one piece",
           [AutofixSettings.looksLikeRoutine(" trig_made-up_1\n"), AutofixSettings.looksLikeRoutine("trig_"),
            AutofixSettings.looksLikeToken("sk-ant-made up")], [true, false, false])
    let team = try? JSONDecoder().decode(TeamConfig.self, from: Data(#"{"readonly":{"value":false,"from":""},"sources":[],"projects":{"shop":{"approvals":{"value":1,"from":"file a"}}},"observers":{"value":["sam"],"from":{"sam":"file b"}}}"#.utf8))
    expect("r9e team: observers and where settings come from", team?.origins ?? [], ["shop: file a", "sam: file b"])
    var rules = RulesConfig()
    rules.rules = [.init(name: "a", then: .hold), .init(name: "b")]
    rules.duplicate(rules.rules[0].id)
    expect("r9e rules: the copy sits below and is its own", rules.rules.map(\.name), ["a", "a", "b"])
    expect("r9e rules: with its own id", Set(rules.rules.map(\.id)).count, 3)
}

@MainActor private func r9eCSV() {
    var e = JournalEntry(at: Date(timeIntervalSince1970: 0), platform: "vercel", name: "shop", result: "live", seconds: 7,
                         detail: nil, sha: "abc1234", deployId: "dpl_1")
    e.source = "mcp"; e.trigger = "menubar"
    let comma = Journal.csv([e], perBuild: { _ in 0.126 }).components(separatedBy: "\n")
    expect("r9e csv: the header names sha, deploy id and source", comma[0],
           "time,platform,project,result,seconds,detail,note,sha,deploy_id,source,trigger,usd_estimate")
    expect("r9e csv: they are in the row", comma[1].hasSuffix(",\"abc1234\",\"dpl_1\",\"mcp\",\"menubar\",0.13"), true)
    let semi = Journal.csv([e], perBuild: { _ in 0.126 }, semicolon: true).components(separatedBy: "\n")
    expect("r9e csv: semicolons", semi[0].hasPrefix("time;platform;project;"), true)
    expect("journal: a trigger is kept and named", e.started(by: "palette").trigger.flatMap(DeployTrigger.init(rawValue:)), DeployTrigger.palette)
    expect("journal: an entry without one stays without", e.started(by: nil).trigger == nil, true)
    expect("r9e csv: a decimal comma with them", semi[1].hasSuffix(";\"mcp\";\"menubar\";0,13"), true)
}
