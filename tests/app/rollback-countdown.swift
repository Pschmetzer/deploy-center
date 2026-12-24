// The automatic rollback goes to production without a click: when it does and when it must not.
// `rollback` is only recorded, sites answer from a fake. All names are made up.

import Foundation

private final class RollbackCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var rollbacks: Int { lock.lock(); defer { lock.unlock() }; return list.filter { $0.contains("rollback") }.count }
}

@MainActor func suite_rollback_countdown() {
    func spin(_ seconds: Double = 3, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    let d = UserDefaults.standard
    let keys = ["autoRollback", "watchMinutes", "undoSeconds", "watchState", "watchStateURL"]
    let old = keys.map { d.object(forKey: $0) }
    d.set(30, forKey: "undoSeconds")
    Store.rollbackNanos = 30_000_000
    Store.siteNanos = 1_000_000
    defer {
        Tool.testRunner = nil; Store.rollbackNanos = nil; Store.siteNanos = nil; Store.probeFake = nil
        for (k, v) in zip(keys, old) { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } }
    }

    let link = "https://shop.example"
    var calls = RollbackCalls()
    /// A store with one row that rolls back by itself; a new record of the calls.
    func store() -> (Store, Item) {
        let record = RollbackCalls(); calls = record
        Tool.testRunner = { args in record.add(args); return Data(#"{"id":"dpl_1"}"#.utf8) }
        let st = Store()
        st.items[.vercel] = [item(changed: true, commits: 1)]
        let row = st.items[.vercel]![0]
        st.setRollsBack(row, true)
        return (st, row)
    }

    var (st, row) = store()
    st.countDownToRollback(row, link, 500)
    spin { calls.rollbacks > 0 }
    expect("countdown: runs out and rolls back", calls.rollbacks, 1)

    (st, row) = store()
    st.countDownToRollback(row, link, 500)
    st.cancelRollback(Store.key(row))
    spin(0.3)
    expect("countdown: Cancel stops it", calls.rollbacks, 0)

    (st, row) = store()
    st.countDownToRollback(row, link, 500)
    _ = st.enqueue([Store.Job(item: row)])
    expect("countdown: a new deploy ends it", st.rollbackCountdowns.count, 0)
    spin(0.3)
    expect("countdown: nothing rolled back under the new deploy", calls.rollbacks, 0)
    st.cancel(st.items[.vercel]![0])

    (st, row) = store()
    st.teamObserver = true
    st.countDownToRollback(row, link, 500)
    expect("countdown: none in observer mode", st.rollbackCountdowns.count, 0)
    spin(0.3)
    expect("countdown: observer rolls nothing back", calls.rollbacks, 0)

    // After going live: a 500 rolls back (the control), a 404 may only be a wrong path.
    func check(_ st: Store, _ row: Item) {
        nonisolated(unsafe) var done = false
        Task { @MainActor in await st.checkSite(row, [link], mayRollBack: true); done = true }
        spin { done }
    }
    Store.probeFake = { _ in 500 }
    (st, row) = store()
    check(st, row)
    spin { calls.rollbacks > 0 }
    expect("after live: a 500 rolls back", calls.rollbacks, 1)
    Store.probeFake = { _ in 404 }
    (st, row) = store()
    check(st, row)
    expect("after live: a 404 starts no countdown", st.rollbackCountdowns.count, 0)
    spin(0.3)
    expect("after live: a 404 rolls nothing back", calls.rollbacks, 0)

    // A watch picked up after a restart of the app warns, and never rolls back by itself.
    Store.probeFake = { _ in 500 }
    d.set(15, forKey: "watchMinutes")
    (st, row) = store()
    d.set([Store.key(row): ["until": Date().addingTimeInterval(60).timeIntervalSince1970]], forKey: "watchState")
    d.set([Store.key(row): link], forKey: "watchStateURL")
    let before = st.messages.first?.id   // the list on disk already holds earlier failures
    st.resumeWatches()
    expect("resumed watch: running", st.watches.count, 1)
    spin { st.watches.isEmpty }
    expect("resumed watch: saw the site fail and warned", st.messages.first?.ok == false && st.messages.first?.id != before, true)
    expect("resumed watch: no countdown", st.rollbackCountdowns.count, 0)
    spin(0.3)
    expect("resumed watch: nothing rolled back", calls.rollbacks, 0)
}
