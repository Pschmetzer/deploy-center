// Scanning alerts (ScanAlerts.swift, `deploys scan-alerts`).
import Foundation

func suite_scan_alerts() {
    let json = #"{"repos":[{"repo":"acme/shop","projects":["vercel:shop"],"secretsReadable":true,"codeReadable":true,"secrets":[{"number":1,"type":"Stripe API Key","created":"2026-11-20T10:00:00Z","validity":"active","url":"u","ageDays":9}],"code":[{"number":4,"rule":"Reflected XSS","severity":"high","tool":"CodeQL","path":"src/page.js","created":"2026-11-01T00:00:00Z","url":"u","ageDays":29},{"number":5,"rule":"Unused","severity":"note","tool":"CodeQL","path":null,"created":null,"url":"u","ageDays":null}],"worst":"high","high":1}],"secrets":1,"active":1,"code":2,"high":1,"secretsOff":[],"codeOff":["acme/clean"],"noRepo":0}"#
    let r = ScanAlertsReport.parse(Data(json.utf8))
    expect("scan-alerts: read", "\(r?.secrets ?? 0) \(r?.code ?? 0) \(r?.codeOff.count ?? 0)", "1 2 1")
    expect("scan-alerts: a broken answer is nil", ScanAlertsReport.parse(Data("[]".utf8)) == nil, true)
    expect("scan-alerts: the headline", r!.summary, L("1 leaked secret, 2 code alerts (1 critical or high). 1 repo: scanning off or not readable.",
                                             "1 geleaktes Secret, 2 Code-Warnungen (1 kritisch oder hoch). 1 Repo: Scanning aus oder nicht lesbar."))
    expect("scan-alerts: the line", ScanAlertsReport.line(r!.repos[0]), "Stripe API Key" + L(" (still valid)", " (noch gültig)") + " · 1 high, 1 note")
    let none = ScanAlertsReport(repos: [], secrets: 0, active: 0, code: 0, high: 0, secretsOff: [], codeOff: [])
    expect("scan-alerts: none", none.summary, L("No open secret-scanning or code-scanning alert.", "Keine offene Secret- oder Code-Scanning-Warnung."))
    let dark = ScanAlertsReport(repos: [], secrets: 0, active: 0, code: 0, high: 0, secretsOff: ["acme/shop", "acme/api"], codeOff: ["acme/shop"], readable: 0)
    expect("scan-alerts: nothing readable is no all-clear", dark.summary, L("2 repos: scanning off or not readable.", "2 Repos: Scanning aus oder nicht lesbar."))
    let part = ScanAlertsReport(repos: [], secrets: 0, active: 0, code: 0, high: 0, secretsOff: [], codeOff: ["acme/clean"], readable: 2)
    expect("scan-alerts: a repo that is off is named", part.summary, L("No open alert where it could be read. 1 repo: scanning off or not readable.",
                                                                      "Keine offene Warnung, soweit lesbar. 1 Repo: Scanning aus oder nicht lesbar."))
}
