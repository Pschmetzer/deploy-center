// Old environment variables (EnvAge.swift, `deploys env-age`): reading the report, the headline, the lines.
import Foundation

func suite_env_age() {
    let json = #"{"days":180,"projects":[{"project":"shop","platform":"vercel","total":3,"old":2,"vars":[{"key":"STRIPE_KEY","targets":["production"],"days":462},{"key":"OLD_TOKEN","targets":[],"days":null}]}]}"#
    let r = EnvAgeReport.parse(Data(json.utf8))
    expect("env age: read", r?.projects.first?.vars.map(\.key) ?? [], ["STRIPE_KEY", "OLD_TOKEN"])
    expect("env age: a broken answer is nil", EnvAgeReport.parse(Data("[]".utf8)) == nil, true)
    expect("env age: headline", r?.summary ?? "", L("2 variables unchanged for 180 days or more.", "2 Variablen seit 180 Tagen oder länger unverändert."))
    expect("env age: a line", EnvAgeReport.line(r!.projects[0].vars[0]), L("STRIPE_KEY – 462 days (production)", "STRIPE_KEY – 462 Tage (production)"))
    expect("env age: age unknown", EnvAgeReport.line(r!.projects[0].vars[1]), L("OLD_TOKEN – age unknown", "OLD_TOKEN – Alter unbekannt"))
    let late = EnvAgeReport.parse(Data(#"{"days":180,"projects":[{"project":"shop","platform":"vercel","total":1,"old":0,"vars":[],"changed":["API_URL"]}]}"#.utf8))
    expect("env age: changed since the deploy", late?.summary ?? "", L("No variable is older than 180 days.", "Keine Variable ist älter als 180 Tage.") + " " + L("1 changed since the live deploy.", "1 seit dem Live-Deploy geändert."))
    expect("env age: none", EnvAgeReport(days: 90, projects: []).summary, L("No variable is older than 90 days.", "Keine Variable ist älter als 90 Tage."))
}
