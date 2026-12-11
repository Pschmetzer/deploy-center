// App tests: round 19 (app), the main window (docs/IDEEN-19-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round19_main() {
    // 9: the usual build time of the ticked rows.
    expect("19-9 range", TickedBuild.text([2, 4, 3]), L("usual build: 2–4 min", "üblicher Build: 2–4 min"))
    expect("19-9 one time", TickedBuild.text([3, 3]), L("usual build: 3 min", "üblicher Build: 3 min"))
    expect("19-9 one missing", TickedBuild.text([3, nil]),
           L("usual build: 3 min · no time for 1 project", "üblicher Build: 3 min · für 1 Projekt keine Zeit"))
    expect("19-9 none known", TickedBuild.text([nil, nil]), nil as String?)
    expect("19-9 nothing ticked", TickedBuild.text([]), nil as String?)
}
