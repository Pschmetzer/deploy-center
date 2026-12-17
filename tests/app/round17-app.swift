// App tests: round 17 of the Mac app ideas (docs/IDEEN-17-app.md). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_app() {
    // 3: the error of a failure from an earlier run, from the journal.
    do {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func entry(_ result: String, _ at: Date, _ detail: String?, name: String = "app") -> JournalEntry {
            JournalEntry(at: at, platform: "Vercel", name: name, result: result, seconds: nil, detail: detail)
        }
        let list = [entry("live", t0, nil), entry("failed", t0.addingTimeInterval(600), "Build failed: missing module\nmore"),
                    entry("skipped", t0.addingTimeInterval(700), "nothing to do"),
                    entry("failed", t0, "old", name: "api"), entry("live", t0.addingTimeInterval(60), nil, name: "api")]
        let last = Journal.lastEnded(list)
        expect("17-3 last ended: the failure, skipped does not count", last["Vercel/app"]?.result ?? "", "failed")
        expect("17-3 last ended: a later live wins", last["Vercel/api"]?.result ?? "", "live")
        var f = failedItem(); f.lastAt = t0.addingTimeInterval(300)
        expect("17-3 earlier error shown", Row.earlierError(f, last["Vercel/app"]) ?? "nil", "Build failed: missing module\nmore")
        expect("17-3 first line of it", Row.firstLine(Row.earlierError(f, last["Vercel/app"]) ?? ""), "Build failed: missing module")
        expect("17-3 not after a live deploy", Row.earlierError(f, last["Vercel/api"]) ?? "nil", "nil")
        var newer = f; newer.lastAt = t0.addingTimeInterval(3600)
        expect("17-3 not for an older failure", Row.earlierError(newer, last["Vercel/app"]) ?? "nil", "nil")
        var running = f; running.state = .running("Building")
        expect("17-3 not while a deploy runs", Row.earlierError(running, last["Vercel/app"]) ?? "nil", "nil")
        expect("17-3 not on a green row", Row.earlierError(green, last["Vercel/app"]) ?? "nil", "nil")
        expect("17-3 not without text", Row.earlierError(f, entry("failed", t0.addingTimeInterval(600), "  ")) ?? "nil", "nil")
        expect("17-3 not without a journal line", Row.earlierError(f, nil) ?? "nil", "nil")
    }
}
