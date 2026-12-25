// App tests: is:risky and the risk sort (RiskRank.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_risk_rank() {
    expect("is:risky is an operator", SearchQuery("is:risky").risky, true)
    expect("is:risky is no typo", SearchQuery("is:risky").typo == nil, true)
    expect("chip token", QuickFilter.risky.active(in: "x is:risky"), true)
    expect("risk chip key is free", Set(QuickFilter.allCases.map(\.key)).count, QuickFilter.allCases.count)

    var i = Item(id: "a", name: "atlas", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    let json = #"{"level":"yellow","reasons":[{"kind":"migrations","level":"yellow","files":["db/1.sql"],"text":"x"}]}"#
    i.risk = try? JSONDecoder().decode(Risk.self, from: Data(json.utf8))
    i.changed = true
    i.pendingCommits = RiskRank.bigQueue - 1
    expect("no chip for a small yellow queue", RiskRank.chip(i) == nil, true)
    i.pendingCommits = RiskRank.bigQueue
    expect("chip for a migration in a big queue", RiskRank.chip(i) != nil, true)
}
