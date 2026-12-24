// App tests, round 15 (security): safety switches survive "Reset to defaults", the owner check guards loosening.
// Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round15_security() {
    let reset = Set(SettingsTab.allCases.flatMap(\.defaultsKeys))
    for k in SettingsTab.protectedKeys { expect("reset keeps \(k)", reset.contains(k), false) }
    expect("reset: owner check key is protected", SettingsTab.protectedKeys.contains(OwnerCheck.key), true)

    typealias W = DeployWindowConfig
    let fri = W.Rule(days: ["fri"], from: "15:00"), sat = W.Rule(days: ["sat"])
    expect("window: adding a block does not loosen", W.loosens(from: W(deny: [fri]), to: W(deny: [fri, sat])), false)
    expect("window: removing a block loosens", W.loosens(from: W(deny: [fri, sat]), to: W(deny: [fri])), true)
    expect("window: emptying loosens", W.loosens(from: W(deny: [fri]), to: W()), true)
    expect("window: no change does not loosen", W.loosens(from: W(deny: [fri]), to: W(deny: [fri])), false)
    let friWhy = W.Rule(days: ["fri"], from: "15:00", reason: "Release freeze")
    expect("window: only the reason text changed does not loosen", W.loosens(from: W(deny: [fri]), to: W(deny: [friWhy])), false)
    expect("window: a changed time loosens", W.loosens(from: W(deny: [friWhy]), to: W(deny: [W.Rule(days: ["fri"], from: "16:00", reason: "Release freeze")])), true)

    typealias R = RulesConfig
    let notify = R.Rule(name: "n", then: .notify), ship = R.Rule(name: "s", then: .deploy)
    var off = ship; off.enabled = false
    expect("rules: a new deploy rule asks", R.addsDeploy(from: R(rules: [notify]), to: R(rules: [notify, ship])), true)
    expect("rules: a disabled deploy rule does not", R.addsDeploy(from: R(), to: R(rules: [off])), false)
    expect("rules: an unchanged deploy rule does not", R.addsDeploy(from: R(rules: [ship]), to: R(rules: [ship])), false)
    expect("rules: a notify rule does not", R.addsDeploy(from: R(), to: R(rules: [notify])), false)
    let hold = R.Rule(name: "h", then: .hold)
    var holdOff = hold; holdOff.enabled = false
    var holdNarrow = hold; holdNarrow.projects = ["vercel/x"]
    expect("rules: removing a hold rule asks", R.weakensHold(from: R(rules: [hold, ship]), to: R(rules: [ship])), true)
    expect("rules: switching a hold rule off asks", R.weakensHold(from: R(rules: [hold, ship]), to: R(rules: [holdOff, ship])), true)
    expect("rules: changing a hold rule asks", R.weakensHold(from: R(rules: [hold, ship]), to: R(rules: [holdNarrow, ship])), true)
    expect("rules: moving a deploy rule above a hold rule asks", R.weakensHold(from: R(rules: [hold, ship]), to: R(rules: [ship, hold])), true)
    expect("rules: an unchanged hold rule does not ask", R.weakensHold(from: R(rules: [hold, ship]), to: R(rules: [hold, ship])), false)
    expect("rules: adding a hold rule does not ask", R.weakensHold(from: R(rules: [ship]), to: R(rules: [hold, ship])), false)
    expect("rules: a switched-off hold rule going away does not ask", R.weakensHold(from: R(rules: [holdOff, ship]), to: R(rules: [ship])), false)
}
