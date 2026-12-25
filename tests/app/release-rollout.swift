// What a row may start when the host has nothing newer (Firebase), and a Vercel Rolling Release (Model.swift).
import Foundation

@MainActor func suite_release_rollout() {
    let json = #"{"name":"docs","nothingNewer":true,"rollout":{"percent":10,"stage":1,"stages":3,"paused":false}}"#
    guard let p = try? JSONDecoder().decode(VercelProject.self, from: Data(json.utf8)) else { return expect("release: the row decodes", false, true) }
    let i = p.item(id: "docs", platform: .vercel, detail: "", note: nil, link: nil, latestState: nil)
    expect("release: nothing newer, no deploy and no tick", "\(ListKeys.canDeploy(i, observer: false)) \(ListKeys.canTick(i))", "false false")
    expect("release: still deployable, so rollback stays", i.deployable, true)
    expect("release: said so to Siri", IntentText.deployRefusal(i, observer: false)?.contains(L("nothing newer", "nichts Neueres")) ?? false, true)
    expect("rollout: percent and stage", i.rollout?.text ?? "", L("Rollout 10 %, stage 1/3", "Rollout 10 %, Stufe 1/3"))
    expect("rollout: in the row's notes", Row.gapTexts(i).contains(i.rollout?.text ?? "-"), true)
}
