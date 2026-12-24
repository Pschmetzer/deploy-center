// App tests: autofix-progress. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_autofix_progress() {
    // Each hand-over says where it stands, endings included (the row chip hides those).
    func f(_ json: String) -> AutofixReport.Fire { fire(#"{"fires":["# + json + "]}").fires[0] }
    expect("working: fresh, no PR", f(#"{"at":1,"project":"app","status":"fired"}"#).outcome(now: soon) == .working, true)
    expect("no PR long after", f(#"{"at":1,"project":"app","status":"fired"}"#).outcome(now: late) == .noPR, true)
    expect("PR open", f(#"{"at":1,"project":"app","status":"fired","prNumber":4,"prState":"open"}"#).outcome(now: late) == .prOpen(4), true)
    expect("PR closed", f(#"{"at":1,"project":"app","status":"fired","prNumber":4,"prState":"closed"}"#).outcome() == .prClosed(4), true)
    expect("merged", f(#"{"at":1,"project":"app","status":"fired","prNumber":4,"mergedSha":"abc"}"#).outcome() == .merged(4), true)
    expect("live", f(#"{"at":1,"project":"app","status":"fired","prNumber":4,"mergedSha":"abc","redeployedSha":"abc"}"#).outcome() == .live, true)
    expect("green again without PR", f(#"{"at":1,"project":"app","status":"fired","done":true}"#).outcome() == .greenAgain, true)
    expect("done but red now is not green", f(#"{"at":1,"project":"app","status":"fired","done":true}"#).outcome(failedNow: true) == .endedStillRed, true)
    expect("rate limit", f(#"{"at":1,"project":"app","status":"ratelimited"}"#).outcome() == .rateLimited, true)

    let w = f(#"{"at":1,"project":"app","status":"fired","sha":"9f942f0ef518","reason":"error TS2322: bad type"}"#)
    expect("working text names the time", w.progressText(now: soon).contains("1"), true)
    let lines = w.detailLines(now: soon)
    expect("steps: handed over ticked, PR not", lines[0].hasPrefix("✓") && lines[1].hasPrefix("○"), true)
    expect("the error is shown", lines.contains { $0.contains("TS2322") }, true)
    expect("the commit is short", lines.contains { $0.hasSuffix("9f942f0") }, true)
    let m = f(#"{"at":1,"project":"app","status":"fired","prNumber":4,"mergedSha":"abc"}"#).detailLines()
    expect("merged: three steps ticked", m.prefix(4).filter { $0.hasPrefix("✓") }.count, 3)

    let open = f(#"{"at":1,"project":"app","status":"fired","prNumber":4,"prState":"open"}"#)
    expect("steps say the next run merges it with auto-merge", open.detailLines(autoMerge: true).contains("→ " + open.progressText(autoMerge: true)), true)

    expect("short reason stays whole", AutofixReport.Fire.clipped("build failed", 90), "build failed")
    expect("long reason ends at a word", AutofixReport.Fire.clipped("one two three four", 10), "one two…")
    expect("long reason without a space is cut", AutofixReport.Fire.clipped("abcdefghij", 4), "abcd…")
    expect("lines are joined", AutofixReport.Fire.clipped("a\nb", 90), "a b")

    // The menu: newest per project, old ones left out, a headline that counts.
    let r = fire(#"{"summary":{"handedOver":9,"opened":3,"merged":2},"fires":[{"at":100,"project":"a","platform":"vercel","status":"fired"},{"at":200,"project":"a","platform":"vercel","status":"fired","prNumber":5,"prState":"open"},{"at":150,"project":"b","platform":"vercel","status":"fired","done":true},{"at":1,"project":"old","platform":"vercel","status":"fired"}]}"#)
    let now = Date(timeIntervalSince1970: 1 + 24 * 3600 + 10)
    let recent = r.recent(now: now)
    expect("newest per project, old dropped", recent.map(\.project), ["a", "b"])
    expect("summary decodes", "\(r.summary?.handedOver ?? 0) \(r.summary?.merged ?? 0)", "9 2")
    expect("headline counts", AutofixMenuSection.headline(recent, now: now).contains("1"), true)
    // Claude still building on this Mac and a hand-over behind the rate limit are not "need you".
    let busy = [f(#"{"at":1,"project":"m","status":"fired","engine":"local","alive":true}"#), f(#"{"at":1,"project":"r","status":"ratelimited"}"#)]
    expect("local work counts as working, rate limit as waiting", AutofixMenuSection.headline(busy, now: soon),
           L("1 working", "1 in Arbeit") + " · " + L("1 waiting", "1 wartet"))
}
