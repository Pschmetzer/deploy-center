// App tests: small fixes of the main window. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_main_window_fixes() {
    // Rows of a folded repo are not on screen; a repo with one row has no header to fold.
    var a = item(.vercel), b = item(.render), c = item(.vercel)
    a.repo = "o/r"; b.repo = "o/r"; c.repo = "o/single"
    expect("folded rows left out", HiddenTicks.unfolded([a, b, c], collapsed: ["o/r", "o/single"]).map(Store.key), [Store.key(c)])
    expect("nothing folded", HiddenTicks.unfolded([a, b, c], collapsed: []).count, 3)

    expect("closed window without a reason", MainTexts.windowClosed(" ").contains(": ."), false)
    expect("closed window with a reason", MainTexts.windowClosed("release week").contains("release week"), true)
    let both = MainTexts.missingTools(["curl", "perl"])
    expect("both tools named", both.contains("curl") && both.contains("perl"), true)
    expect("only curl", MainTexts.missingTools(["curl"]).contains("perl"), false)
    expect("nothing to add to the question", MainTexts.confirmNote(sha: nil, clearCache: false), "")

    // "Put the merged fix live" on a row asks about that project alone, never about everything ticked.
    let fixButton = (try? String(contentsOfFile: "app/MainWindow.swift", encoding: .utf8))?
        .components(separatedBy: "onDeployMerged:").dropFirst().first?.components(separatedBy: "onPromote:").first ?? ""
    expect("merged fix button: asks about its own row", fixButton.contains("askDeployItem = item"), true)
    expect("merged fix button: leaves the ticks alone", fixButton.contains("confirming = true") || fixButton.contains("toggle("), false)
}
