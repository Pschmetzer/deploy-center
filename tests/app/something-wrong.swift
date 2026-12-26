// App tests: something-wrong. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_something_wrong() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var i = failedItem()
    i.lastAt = now.addingTimeInterval(-3600)
    expect("offered an hour after a deploy", SomethingWrong.offered(i, observer: false, now: now), true)
    expect("not for an observer", SomethingWrong.offered(i, observer: true, now: now), false)
    i.lastAt = now.addingTimeInterval(-SomethingWrong.window - 1)
    expect("not after the window", SomethingWrong.offered(i, observer: false, now: now), false)
    i.lastAt = nil
    expect("not without a deploy", SomethingWrong.offered(i, observer: false, now: now), false)

    let a = SomethingWrong.answer(Data(#"{"project":"web","suggestion":"fix","facts":[{"code":"migrations","n":2},{"code":"new-code"}],"reasons":["x"]}"#.utf8))
    expect("way-back decodes", a?.suggestion ?? "", "fix")
    expect("an unknown fact is left out", (a?.facts ?? []).compactMap(SomethingWrong.reason).count, 1)
    for code in ["build-failed", "no-earlier", "files-unread", "migrations", "no-migration", "small", "long-live", "lockfiles"] {
        expect("\(code) has a sentence", SomethingWrong.reason(.init(code: code, n: 1)) != nil, true)
    }
}
