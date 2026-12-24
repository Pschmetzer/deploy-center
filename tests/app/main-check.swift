// Main check (MainCheckCard.swift, `deploys main-check status --json`): reading the results, the headline, the suspects.
import Foundation

func suite_main_check() {
    let json = #"{"acme/web":{"sha":"abc","ok":false,"at":1,"lastGreen":null,"suspects":[{"sha":"x","pr":9,"title":"feat-c"},{"sha":"y","pr":8,"title":"feat-b"}],"tail":[]},"acme/api":{"sha":"def","ok":true,"at":2,"lastGreen":"def","suspects":[],"tail":[]}}"#
    let r = MainCheck.parse(Data(json.utf8)) ?? [:]
    expect("main check: two repos read", r.keys.sorted(), ["acme/api", "acme/web"])
    expect("main check: headline red", MainCheck.summary(r), L("Main is red in 1 repo.", "Main ist in 1 Repo rot."))
    expect("main check: headline green", MainCheck.summary(["acme/api": r["acme/api"]!]), L("Main is green everywhere.", "Main ist überall grün."))
    expect("main check: headline none", MainCheck.summary([:]), L("No main was checked yet.", "Noch kein main geprüft."))
    expect("main check: suspects", MainCheck.suspects(r["acme/web"]!), L("Suspects: ", "Verdächtige: ") + "#9, #8")
    expect("main check: a broken answer is nil", MainCheck.parse(Data("[".utf8)) == nil, true)
    let said = { (s: String) in MainCheck.outcome(s, config: "~/c.json") }
    expect("main check: a busy Mac offers to check anyway", said("main-check: the Mac is not green (red), nothing was checked.").busy, true)
    expect("main check: nothing set up names the file", said("main-check: nothing configured. Put {} into /x").note.contains("~/c.json"), true)
    expect("main check: nothing new is not \"checked\"", said("main-check: nothing new to check.").note == said("acme/web: main is green at 1").note, false)
    expect("main check: suspect link", MainCheck.prURL(repo: "acme/web", pr: 9)?.absoluteString, "https://github.com/acme/web/pull/9")
    expect("main check: odd repo name has no link", MainCheck.prURL(repo: "acme/web/../x", pr: 9) == nil, true)
}
