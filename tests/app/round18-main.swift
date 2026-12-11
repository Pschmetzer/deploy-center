// App tests: round 18 (app), the main window (docs/IDEEN-18-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round18_main() {
    // 9: ticked rows that the list does not show.
    let a = item(.vercel), b = item(.render)
    expect("18-9 all shown: none hidden", HiddenTicks.count(selected: [a, b], visible: [a, b]), 0)
    expect("18-9 one filtered out", HiddenTicks.count(selected: [a, b], visible: [a]), 1)
    expect("18-9 nothing ticked", HiddenTicks.count(selected: [], visible: [a]), 0)
    expect("18-9 text", HiddenTicks.text(2), L("2 ticked rows are filtered out", "2 angehakte Zeilen sind ausgefiltert"))
    expect("18-9 text, one", HiddenTicks.text(1), L("1 ticked row is filtered out", "1 angehakte Zeile ist ausgefiltert"))
}
