// App tests: round 17 (app), idea 9: queueText is cached per queue state. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_queuecache() {
    let st = Store()
    let a = item(changed: true, commits: 1)
    st.items[.vercel] = [a]
    expect("17-9 not queued: no queue text", st.queueText(a) ?? "nil", "nil")
    expect("17-9 asked again: the same (from the cache)", st.queueText(a) ?? "nil", "nil")
    var b = a; b.state = .queued
    st.items[.vercel] = [b]
    expect("17-9 a changed list is asked anew (still not in the queue)", st.queueText(b) ?? "nil", "nil")
}
