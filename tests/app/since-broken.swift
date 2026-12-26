// "Broken since when?" (SinceBroken.swift): reading `deploys since-incident --json`.
import Foundation

func suite_since_broken() {
    let json = #"{"at":"2026-06-15T12:00:00Z","hours":48,"deploys":[{"platform":"Vercel","project":"shop","at":"2026-06-15T11:00:00Z","kind":"deploy","minutesBefore":60,"sha":"abcdef1234","repo":"acme/shop","prev":null,"prs":[{"n":7,"title":"Checkout"}],"commits":[]},{"platform":"Render","project":"shop","at":"2026-06-14T11:00:00Z","kind":"rollback","minutesBefore":1500,"sha":null,"repo":null,"prev":null,"prs":[],"commits":[{"sha":"1234567","title":"Fix"}]}]}"#
    let r = SinceIncidentReport.parse(Data(json.utf8))
    expect("since: read", r?.deploys.count ?? 0, 2)
    expect("since: this host only", r?.of(host: "Vercel").map(\.minutesBefore) ?? [], [60])
    expect("since: pull requests first", r?.deploys.first?.took ?? [], ["#7 Checkout"])
    expect("since: else commits", r?.deploys.last?.took ?? [], ["1234567 Fix"])
    expect("since: how long before", [45, 180, 3000].map(SinceIncidentReport.before), ["45 min", "3 h", "2 d"])
    expect("since: the time for the CLI", SinceIncidentReport.argument(Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!), "1970-01-01 00:00")
}
