// "Why is this not live?" (WhyNotLive.swift): the answer of `deploys why --offline --json`, decoded with the app's model.
import Foundation

func suite_why_not_live() {
    let json = #"{"project":"vercel:web","offline":true,"held":2,"checks":[{"check":"observer","holds":false,"says":"this Mac may deploy","clear":null},{"check":"lock","holds":true,"says":"web is locked: release","clear":"deploys unlock web"},{"check":"window","holds":true,"says":"the deploy window is closed: all week","clear":"deploys window next (or --force \"why\" once)"}]}"#
    let r = WhyReport.parse(Data(json.utf8))
    expect("why: decoded", r?.project ?? "", "vercel:web")
    expect("why: only the holding checks", r?.holding.map(\.check) ?? [], ["lock", "window"])
    expect("why: the clear command", r?.holding.first?.clear ?? "", "deploys unlock web")
    expect("why: a check without a clear command", r?.checks.first?.clear == nil, true)
    expect("why: garbage is nothing", WhyReport.parse(Data("no".utf8)) == nil, true)
    expect("why: title, one", WhyReport.title(1), L("Why it is not live: 1 reason", "Warum es nicht live ist: 1 Grund"))
    expect("why: title, more", WhyReport.title(3), L("Why it is not live: 3 reasons", "Warum es nicht live ist: 3 Gründe"))
}
