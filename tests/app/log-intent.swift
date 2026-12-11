// App tests: the Shortcuts action "Show the build log": when it opens a log and what it says when it cannot.

import AppKit

@MainActor func suite_log_intent() {
    var deployed = Item(id: "a", name: "atlas", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    deployed.lastAt = Date(timeIntervalSince1970: 1_000)
    let never = Item(id: "b", name: "nova", detail: "", platform: .render, deployable: true, auto: false, note: nil, link: nil)
    expect("log intent: a deployed project has a log", LogIntentText.refusal(deployed, logs: true, demo: "atlas") == nil, true)
    expect("log intent: an unknown platform still tries", LogIntentText.refusal(deployed, logs: nil, demo: "atlas") == nil, true)
    expect("log intent: a platform without logs says so", LogIntentText.refusal(deployed, logs: false, demo: "atlas")?.contains("Vercel") ?? false, true)
    expect("log intent: never deployed, no log", LogIntentText.refusal(never, logs: true, demo: "nova")?.contains("nova") ?? false, true)
    expect("log intent: the shown (masked) name is used", LogIntentText.refusal(never, logs: true, demo: "Demo-1")?.contains("Demo-1") ?? false, true)
}
