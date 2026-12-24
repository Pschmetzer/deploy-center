// "Deploy all ticked" (Store.deploySelected), the critical-name question, and observer mode in enqueue / rollbackNow.
// All names are made up; no real call goes out (Tool.testRunner).

import AppKit

private final class SelCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var all: [[String]] { lock.lock(); defer { lock.unlock() }; return list }
    var starts: [String] { all.filter { $0.dropFirst().first == "deploy-json" || $0.dropFirst().first == "rollback" }.map { $0.prefix(3).joined(separator: " ") }.sorted() }
}

@MainActor func suite_deploy_selected() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    let d = UserDefaults.standard
    let oldUndo = d.object(forKey: "undoSeconds"), oldCritical = d.object(forKey: "criticalProjects")
    d.set(0, forKey: "undoSeconds")   // start at once: no countdown to wait for
    defer {
        CriticalRunCheck.testAnswer = nil; Tool.testRunner = nil
        if let oldUndo { d.set(oldUndo, forKey: "undoSeconds") } else { d.removeObject(forKey: "undoSeconds") }
        if let oldCritical { d.set(oldCritical, forKey: "criticalProjects") } else { d.removeObject(forKey: "criticalProjects") }
    }

    func rows() -> (vercel: [Item], render: [Item]) {
        var shop = item(changed: true, commits: 1); shop.repo = "me/shop"; shop.selected = true
        var hid = Item(id: "hid", name: "hidden-app", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        hid.changed = true; hid.lastSha = "a"; hid.headSha = "b"; hid.pendingCommits = 1; hid.repo = "me/hidden"; hid.ref = "main"; hid.selected = true
        var api = item(.render, changed: true, commits: 1); api.repo = "me/api"; api.selected = true
        return ([shop, hid], [api])
    }
    func ticks(_ st: Store) -> [String] { st.allItems.filter(\.selected).map(Store.key).sorted() }
    func makeStore(_ calls: SelCalls) -> Store {
        Tool.testRunner = { args in
            calls.add(args)
            switch args.dropFirst().first ?? "" {
            case "deploy-json": return Data(#"{"id":"dpl_1","state":"QUEUED"}"#.utf8)
            case "window": return Data(#"{"denied":false}"#.utf8)
            default: throw ToolError(message: "not in this test")
            }
        }
        let st = Store()
        let r = rows()
        st.items[.vercel] = r.vercel; st.items[.render] = r.render
        st.hidden = [Store.key(r.vercel[1])]
        return st
    }

    // A refused name question starts nothing on any platform and keeps every tick.
    let c1 = SelCalls()
    let st1 = makeStore(c1)
    st1.toggleCritical(st1.items[.vercel]![0])
    var asked: [[String]] = []
    CriticalRunCheck.testAnswer = { asked.append($0); return false }
    st1.deploySelected([.vercel, .render])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    expect("sel: the critical project is asked for", asked, [["app"]])
    expect("sel: a refused question starts nothing", c1.starts, [String]())
    expect("sel: a refused question leaves the ticks", ticks(st1), ["render/srv-1", "vercel/app", "vercel/hid"])

    // Accepted: both platforms go out, the hidden project does not and keeps its tick.
    let c2 = SelCalls()
    let st2 = makeStore(c2)
    st2.toggleCritical(st2.items[.vercel]![0])
    CriticalRunCheck.testAnswer = { _ in true }
    st2.deploySelected([.vercel, .render])
    spin { c2.starts.count >= 2 }
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    expect("sel: both platforms start, the hidden project never", c2.starts, ["render deploy-json srv-1", "vercel deploy-json app"])
    expect("sel: a hidden project keeps its tick", ticks(st2), ["vercel/hid"])

    // Observer mode: enqueue and rollbackNow refuse and call nothing.
    let c3 = SelCalls()
    let st3 = makeStore(c3)
    st3.teamObserver = true
    CriticalRunCheck.testAnswer = { _ in true }
    expect("sel: observer enqueue refuses", st3.enqueue([Store.Job(item: st3.items[.vercel]![0])]).count, 0)
    st3.deploySelected([.vercel, .render])
    st3.rollbackNow(st3.items[.vercel]![0])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    expect("sel: observer starts and rolls back nothing", c3.starts, [String]())
    expect("sel: observer keeps the ticks", ticks(st3), ["render/srv-1", "vercel/app", "vercel/hid"])
}
