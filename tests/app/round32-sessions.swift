// Tests for the ideas of round 32 (docs/IDEEN-32-app.md), sessions window.

import Foundation

@MainActor func suite_round32_numbers() {
    // 1: steps>N and cpu>N.
    let busy = controlSession20("b", extra: #","tools":80,"cpu":150"#), calm = controlSession20("c", extra: #","tools":10,"cpu":20"#)
    expect("32-1 steps", [busy, calm].filter { SessionControlText.matches($0, "steps>50") }.map(\.session), ["b"])
    expect("32-1 cpu", [busy, calm].filter { SessionControlText.matches($0, "CPU>100") }.map(\.session), ["b"])
    expect("32-1 no number", SessionControlText.numberToken("steps>many", "steps>") == nil, true)
    expect("32-1 number", SessionControlText.numberToken("steps>12", "steps>") ?? -1, 12.0)
}

@MainActor func suite_round32_bash() {
    // 2: a Bash call runs now.
    let runs = controlSession("r", state: "working", bash: "npm test"), idle = controlSession("i", state: "working")
    expect("32-2 is:bash", [runs, idle].filter { SessionControlText.matches($0, "is:bash") }.map(\.session), ["r"])
}
