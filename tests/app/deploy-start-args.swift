// What a click in the app hands to `deploys`, and what happens while a start is unanswered.
// Nothing is started: every call is only recorded. All names are made up.

import Foundation

private final class StartCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    private var released = false
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    func release() { lock.lock(); released = true; lock.unlock() }
    var isReleased: Bool { lock.lock(); defer { lock.unlock() }; return released }
    func with(_ verb: String) -> [[String]] { lock.lock(); defer { lock.unlock() }; return list.filter { $0.count > 1 && $0[1] == verb } }
}

@MainActor func suite_deploy_start_args() {
    func spin(_ seconds: Double = 5, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    let d = UserDefaults.standard
    let oldUndo = d.object(forKey: "undoSeconds")
    d.set(0, forKey: "undoSeconds")
    Store.pollNanos = 5_000_000
    defer {
        Tool.testRunner = nil; Store.pollNanos = nil
        if let oldUndo { d.set(oldUndo, forKey: "undoSeconds") } else { d.removeObject(forKey: "undoSeconds") }
    }
    func store(_ p: Platform = .vercel) -> (Store, Item) {
        let st = Store()
        st.items[p] = [item(p, changed: true, commits: 1)]
        return (st, st.items[p]![0])
    }

    // Every option of a job reaches the script: without --preview a preview would go live.
    var calls = StartCalls()
    func record(timeout: Bool) {
        let c = StartCalls(); calls = c
        Tool.testRunner = { args in
            c.add(args)
            if timeout && args.contains("deploy-json") { throw ToolError(message: "no answer", timedOut: true) }
            throw ToolError(message: "not in this test")
        }
    }
    record(timeout: false)
    var (st, row) = store()
    var job = Store.Job(item: row)
    job.preview = true; job.sha = "abc1234"; job.clearCache = true; job.force = "hotfix"
    st.enqueue([job])
    spin { calls.with("deploy-json").count == 1 && st.running == 0 }
    expect("start: all options handed on", calls.with("deploy-json"),
           [["vercel", "deploy-json", "app", "--preview", "--sha", "abc1234", "--clear-cache", "--force", "hotfix"]])
    record(timeout: false)
    (st, row) = store()
    st.enqueue([Store.Job(item: row)])
    spin { calls.with("deploy-json").count == 1 && st.running == 0 }
    expect("start: a plain deploy has no options", calls.with("deploy-json"), [["vercel", "deploy-json", "app"]])

    // A start without an answer may build all the same: no second build, no rollback over it.
    record(timeout: false)
    (st, row) = store()
    st.rollbackNow(row)
    spin { !calls.with("rollback").isEmpty && !st.items[.vercel]![0].state.isActive }
    expect("unsure: without one a rollback goes out", calls.with("rollback").count, 1)
    record(timeout: true)
    (st, row) = store()
    st.enqueue([Store.Job(item: row)])
    spin { st.running == 0 && !st.items[.vercel]![0].state.isActive }
    expect("unsure: the first start went out", calls.with("deploy-json").count, 1)
    expect("unsure: a second click queues nothing", st.enqueue([Store.Job(item: st.items[.vercel]![0])]).count, 0)
    st.rollbackNow(st.items[.vercel]![0])
    spin(0.3)
    expect("unsure: no second build", calls.with("deploy-json").count, 1)
    expect("unsure: no rollback either", calls.with("rollback").count, 0)

    // Cancel while the start is still on its way: kept, and sent once when the id is there.
    let held = StartCalls()
    Tool.testRunner = { args in
        held.add(args)
        if args.contains("deploy-json") {
            while !held.isReleased { try await Task.sleep(nanoseconds: 5_000_000) }
            return Data(#"{"id":"dpl_1"}"#.utf8)
        }
        if args.contains("status") { return Data(#"{"id":"dpl_1","state":"CANCELED"}"#.utf8) }
        if args.contains("cancel") { return Data("{}".utf8) }
        throw ToolError(message: "not in this test")
    }
    (st, row) = store()
    st.enqueue([Store.Job(item: row)])
    spin { !held.with("deploy-json").isEmpty }
    st.cancel(st.items[.vercel]![0])
    expect("cancel while starting: nothing to cancel yet", held.with("cancel").count, 0)
    held.release()
    spin { !held.with("cancel").isEmpty && st.running == 0 }
    spin(0.3)
    expect("cancel while starting: one cancel after the answer", held.with("cancel"), [["vercel", "cancel", "dpl_1", "--yes"]])

    // Vercel takes the deploy id alone, Render the service and the deploy.
    for (p, want) in [(Platform.vercel, ["vercel", "cancel", "dpl_9", "--yes"]), (.render, ["render", "cancel", "srv-1", "dpl_9", "--yes"])] {
        record(timeout: false)
        (st, row) = store(p)
        st.items[p]![0].deployId = "dpl_9"
        st.items[p]![0].state = .running("building")
        st.cancel(st.items[p]![0])
        spin { !calls.with("cancel").isEmpty }
        spin(0.1)
        expect("cancel: the arguments for \(p.cli)", calls.with("cancel"), [want])
    }
    spin(0.3)   // the reloads after a run end while the fake is still in place
}
