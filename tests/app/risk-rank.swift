// App tests: is:risky and the risk sort (RiskRank.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_risk_rank() {
    expect("is:risky is an operator", SearchQuery("is:risky").risky, true)
    expect("is:risky is no typo", SearchQuery("is:risky").typo == nil, true)
    expect("chip token", QuickFilter.risky.active(in: "x is:risky"), true)
    expect("risk chip key is free", Set(QuickFilter.allCases.map(\.key)).count, QuickFilter.allCases.count)
}
