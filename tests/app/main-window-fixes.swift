// App tests: small fixes of the main window. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_main_window_fixes() {
    // Beside the docked browser the split promises the window's half the same width its content asks for, or it is cut off.
    let mainWindow = (try? String(contentsOfFile: "app/MainWindow.swift", encoding: .utf8)) ?? ""
    expect("docked browser: the split promises the content's width", mainWindow.contains("chrome.frame(minWidth: Self.chromeMinWidth)"), true)
    expect("docked browser: the content asks for the same", mainWindow.contains(".frame(minWidth: Self.chromeMinWidth, minHeight: 540)"), true)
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

    // "Preview this commit" builds the chosen commit, not the newest one.
    let oldUndo = UserDefaults.standard.object(forKey: "undoSeconds")
    UserDefaults.standard.set(60, forKey: "undoSeconds")   // the job waits in the queue, nothing starts
    Tool.testRunner = { _ in throw ToolError(message: "not in this test") }
    let st = Store()
    let p = item()
    st.items[.vercel] = [p]
    ContentView(store: st).deployOne(p, preview: true, sha: "abc1234", clearCache: true)
    if case .deploy(let j)? = st.lastAttempts[Store.key(p)] {
        expect("preview of a commit keeps the commit", "\(j.preview) \(j.sha ?? "newest") \(j.clearCache)", "true abc1234 true")
    } else {
        expect("preview of a commit is queued", false, true)
    }
    st.cancelAll()
    Tool.testRunner = nil
    if let oldUndo { UserDefaults.standard.set(oldUndo, forKey: "undoSeconds") } else { UserDefaults.standard.removeObject(forKey: "undoSeconds") }
}
