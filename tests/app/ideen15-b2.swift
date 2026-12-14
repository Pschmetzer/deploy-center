// IDEEN-15, round B2. All names are made up.
import Foundation

@MainActor func suite_ideen15_b2() {
    expect("b2 load more", [200, 1000, 2000].map { BuildLog.nextLineCount(after: $0) ?? 0 }, [1000, 2000, 0])
    expect("b2 risk unread", ProjectDetail.riskHeadline(nil, hasNewCommits: true, budgetLow: true)?.contains("GitHub") ?? false, true)
    expect("b2 nothing to rate", ProjectDetail.riskHeadline(nil, hasNewCommits: false, budgetLow: false) == nil, true)

    let zoned = DeployWindowSettings.zoned(Data(#"{"deny":[]}"#.utf8), tz: "Europe/Berlin")
    expect("b2 tz written", DeployWindowSettings.zone(in: zoned), "Europe/Berlin")
    expect("b2 tz removed", DeployWindowSettings.zone(in: DeployWindowSettings.zoned(zoned, tz: "")), "")
    expect("b2 unknown tz", DeployWindowSettings.zoned(nil, tz: "No/Where") == nil, true)

    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let freeze = try! JSONDecoder().decode(FreezeReply.self, from: Data(#"{"closedNow":true,"rules":[{"from":"22:00","to":"06:00"}]}"#.utf8))
    expect("b2 opens next morning", freeze.nextChange(now: Date(timeIntervalSince1970: 1_700_000_000), calendar: utc)?.timeIntervalSince1970 ?? 0, 1_700_028_000.0)

    let compare = URL(string: "https://github.com/acme/app/compare/a...main")!
    expect("b2 diff anchor", ProjectDetail.fileDiffURL(compare: compare, file: "a.sql", github: true).fragment?.count ?? 0, 69)
    expect("b2 gitlab keeps the link", ProjectDetail.fileDiffURL(compare: compare, file: "a.sql", github: false) == compare, true)

    let ledger = try! JSONDecoder().decode(LedgerReport.self, from: Data(#"{"total":{},"projects":[{"name":"=x","platform":"vercel","skipped":2}]}"#.utf8))
    expect("b2 csv defused, unknown stays empty", SavingsDetail.csv(ledger).contains("\"'=x\",\"vercel\",0,0,2,,"), true)

    let keys = SettingsText.shortcuts.map(\.keys)
    expect("b2 help lists the catalog", keys.contains("⌘Y") && keys.contains("⇧⌘U"), true)
    expect("b2 scrub ignores case", Demo.scrub("Shop-Api up", words: ["shop-api"], demo: true).contains("Shop-Api"), false)
}
