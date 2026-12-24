// "Check the sites regularly": two failures in a row are said once, the recovery once, nothing is rolled back.
// Sites answer from a fake. All names are made up.

import Foundation

private final class RoundCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var rollbacks: Int { lock.lock(); defer { lock.unlock() }; return list.filter { $0.contains("rollback") }.count }
}

@MainActor func suite_site_rounds() {
    expect("rounds: one failure says nothing", Store.siteStep(fails: 0, good: false).news == nil, true)
    expect("rounds: the second says down", Store.siteStep(fails: 1, good: false).news == .down, true)
    expect("rounds: a third says nothing new", Store.siteStep(fails: 2, good: false).news == nil, true)
    expect("rounds: back after down", Store.siteStep(fails: 3, good: true).news == .back, true)
    expect("rounds: a single blip has no recovery", Store.siteStep(fails: 1, good: true).news == nil, true)

    let calls = RoundCalls()
    Tool.testRunner = { args in calls.add(args); throw ToolError(message: "not in this test") }
    let d = UserDefaults.standard
    let oldRoll = d.object(forKey: "autoRollback")
    defer {
        Tool.testRunner = nil; Store.probeFake = nil
        if let oldRoll { d.set(oldRoll, forKey: "autoRollback") } else { d.removeObject(forKey: "autoRollback") }
    }
    let st = Store()
    st.items[.vercel] = [Item(id: "shop-round", name: "shop-round", detail: "", platform: .vercel, deployable: true,
                              auto: false, note: nil, link: "https://shop.example")]
    st.setRollsBack(st.items[.vercel]![0], true)
    func round(_ code: Int) {
        Store.probeFake = { _ in code }
        nonisolated(unsafe) var done = false
        Task { @MainActor in await st.siteRound(); done = true }
        let end = Date().addingTimeInterval(3)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func saidAbout() -> String { st.messages.first.map { $0.text.contains("shop-round") ? "\($0.id) \($0.ok)" : "" } ?? "" }

    round(500)
    expect("rounds: nothing after one failure", saidAbout(), "")
    round(500)
    let down = saidAbout()
    expect("rounds: said after two", down.hasSuffix("false"), true)
    round(500)
    expect("rounds: said once", saidAbout(), down)
    round(404)
    expect("rounds: a 404 is no recovery", saidAbout(), down)
    round(200)
    expect("rounds: the recovery is said", saidAbout().hasSuffix("true"), true)
    expect("rounds: nothing rolled back", "\(calls.rollbacks) \(st.rollbackCountdowns.count)", "0 0")
}
