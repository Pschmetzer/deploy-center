// App tests: round 17 (app), idea 6: the active filters as chips. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_filters() {
    let raw = "is:failed platform:render repo:shop api is:waiting"
    let ids = ActiveFilters.list(raw, onlyChanged: true).map(\.id).joined(separator: ",")
    expect("17-6 chips in order", ids, "is:failed,is:waiting,platform,repo,text,changed")
    let row = { (chip: Bool) in ActiveFilters.row(raw, onlyChanged: true, platformChip: chip).map(\.id).joined(separator: ",") }
    expect("17-6 the row leaves out what has a chip", row(true), "repo,text,changed")
    expect("17-6 the platform stays without its chip", row(false), "platform,repo,text,changed")
    expect("17-6 none for an empty search", ActiveFilters.list("", onlyChanged: false).count, 0)
    expect("17-6 the text chip quotes the words", ActiveFilters.list("api web", onlyChanged: false).first?.title ?? "", "\u{201C}api web\u{201D}")
    expect("17-6 the platform chip names it", ActiveFilters.list("host:vercel", onlyChanged: false).first?.title ?? "",
           L("Platform: Vercel", "Plattform: Vercel"))
    expect("17-6 remove a token", ActiveFilters.removing("is:failed", from: raw), "platform:render repo:shop api is:waiting")
    expect("17-6 remove the platform", ActiveFilters.removing("platform", from: "host:render api"), "api")
    expect("17-6 remove the repo", ActiveFilters.removing("repo", from: raw), "is:failed platform:render api is:waiting")
    expect("17-6 remove the words, keep operators", ActiveFilters.removing("text", from: raw), "is:failed platform:render repo:shop is:waiting")
    expect("17-6 changed leaves the search", ActiveFilters.removing("changed", from: raw), raw)
    expect("17-6 an unknown platform is text", ActiveFilters.list("platform:nowhere", onlyChanged: false).map(\.id).joined(), "text")
    expect("17-6 any case", ActiveFilters.removing("is:failed", from: "IS:FAILED api"), "api")
}
