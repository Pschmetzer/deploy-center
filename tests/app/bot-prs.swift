// Bot pull requests (BotPRs.swift, `deploys bot-prs`).
import Foundation

func suite_bot_prs() {
    let json = #"{"staleDays":30,"repos":[{"repo":"acme/shop","projects":["vercel:shop"],"prs":[{"number":12,"title":"Bump lodash","bot":"dependabot[bot]","created":"2026-10-01T10:00:00Z","draft":false,"url":"https://github.com/acme/shop/pull/12","ci":"green","ageDays":59,"stale":true},{"number":16,"title":"Lock file maintenance","bot":"renovate[bot]","created":"2026-11-29T10:00:00Z","draft":true,"url":null,"ci":"pending","ageDays":1,"stale":false}],"open":2,"green":1,"failing":0,"stale":1,"oldestDays":59}],"open":2,"green":1,"failing":0,"stale":1,"unreadable":["acme/closed"],"noRepo":0}"#
    let r = BotPRsReport.parse(Data(json.utf8))
    expect("bot-prs: read", "\(r?.open ?? 0) \(r?.repos.first?.prs.count ?? 0) \(r?.unreadable.count ?? 0)", "2 2 1")
    expect("bot-prs: a broken answer is nil", BotPRsReport.parse(Data("[]".utf8)) == nil, true)
    expect("bot-prs: the headline", r!.summary, L("2 open bot pull requests, 1 green, 1 older than 30 days.", "2 offene Bot-Pull-Requests, 1 grün, 1 älter als 30 Tage."))
    expect("bot-prs: a line", BotPRsReport.line(r!.repos[0].prs[0]), "#12 · " + L("59 days", "59 Tage") + " · " + L("checks pass", "Checks grün"))
    expect("bot-prs: a draft", BotPRsReport.line(r!.repos[0].prs[1]), "#16 · " + L("1 day", "1 Tag") + " · " + L("checks running", "Checks laufen") + " · " + L("draft", "Entwurf"))
    let none = BotPRsReport(staleDays: 30, repos: [], open: 0, green: 0, failing: 0, stale: 0, unreadable: [])
    expect("bot-prs: none", none.summary, L("No open Dependabot or Renovate pull request.", "Kein offener Dependabot- oder Renovate-Pull-Request."))
}
