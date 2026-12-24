// IDEEN-15, round C: queue, deploy window file, palette order, check paths, the savings simulation.
// All names are made up.

import AppKit

private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var all: [[String]] { lock.lock(); defer { lock.unlock() }; return list }
}

@MainActor func suite_ideen15_c1() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // 133: double click, rollback while a deploy waits, cancel within the undo time.
    let oldUndo = UserDefaults.standard.object(forKey: "undoSeconds")
    UserDefaults.standard.set(30, forKey: "undoSeconds")
    let calls = CallLog()
    Tool.testRunner = { args in calls.add(args); throw ToolError(message: "not in this test") }
    let st = Store()
    var a = item(changed: true, commits: 1); a.repo = "me/app"
    st.items[.vercel] = [a]
    expect("c1 first click queues", st.enqueue([Store.Job(item: a)]).count, 1)
    expect("c1 second click does nothing", st.enqueue([Store.Job(item: a)]).count, 0)
    expect("c1 queued once", st.queue.count, 1)
    st.rollbackNow(st.items[.vercel]![0])
    expect("c1 no rollback over a waiting deploy", "\(st.items[.vercel]![0].state)", "queued")
    st.cancel(st.items[.vercel]![0])
    expect("c1 cancel in the undo time", "\(st.items[.vercel]![0].state) \(st.queue.count)", "idle 0")
    expect("c1 nothing was started", calls.all.contains { $0.contains("deploy-json") || $0.contains("rollback") }, false)
    Tool.testRunner = nil
    if let oldUndo { UserDefaults.standard.set(oldUndo, forKey: "undoSeconds") } else { UserDefaults.standard.removeObject(forKey: "undoSeconds") }

    // 135: a file the app cannot read is never read as "no rules" and then written over.
    let bom = Data([0xEF, 0xBB, 0xBF]) + Data(#"{"deny":[{"days":["fri"]}]}"#.utf8)
    expect("c1 window.json with a BOM", DeployWindowConfig.unreadable(bom), DeployWindowConfig.parse(bom).deny.isEmpty)
    let commented = Data("// freeze\n{\"deny\":[{\"days\":[\"fri\"]}]}".utf8)
    expect("c1 window.json with a comment", DeployWindowConfig.unreadable(commented), DeployWindowConfig.parse(commented).deny.isEmpty)

    // 136: umlauts, hyphens, and many entries.
    expect("c1 umlaut found without it", fuzzyScore("uber", "Über-Shop") != nil, true)
    expect("c1 a word after a hyphen wins", paletteOrder(query: "api", entries: [("inside", ["shopapi"]), ("word", ["shop-api"])], recent: []), ["word", "inside"])
    let many = (0..<500).map { (id: "p\($0)", texts: ["deploy sample-project-\($0)", "sample-project-\($0) deployen"]) }
    let started = Date()
    let found = paletteOrder(query: "sample 499", entries: many, recent: [])
    expect("c1 500 entries: found", found.first ?? "nil", "p499")
    expect("c1 500 entries: quick (bound is generous, built without -O)", Date().timeIntervalSince(started) < 2, true)

    // 143: check paths.
    expect("c1 a lone percent stays", Store.cleanPath("/100%") ?? "nil", "/100%")
    expect("c1 comma in a query", Store.cleanPaths("/a?x=1&y=2,3"), ["/a?x=1&y=2,3"])
    expect("c1 link with path and query", Store.checkLinks("https://shop.example.com/de?x=1#top", ["/health?c=1"]), ["https://shop.example.com/health?c=1"])
    expect("c1 five paths at most", Store.cleanPaths("/a\n/b\n/c\n/d\n/e\n/f"), ["/a", "/b", "/c", "/d", "/e"])
    expect("c1 the sixth path is known to be left out", Store.allPaths("/a\n/b\n/c\n/d\n/e\n/f").count, 6)

    // 144: two calls at once start one simulation, and cancel ends it.
    let sims = CallLog()
    Tool.testRunner = { args in sims.add(args); try await Task.sleep(nanoseconds: 5_000_000_000); return Data() }
    let model = SavingsModel.shared
    Task { @MainActor in await model.loadSimulation() }
    Task { @MainActor in await model.loadSimulation() }
    spin { !sims.all.isEmpty }
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    expect("c1 one simulation", sims.all.count, 1)
    model.cancelSimulation()
    spin { !model.loadingSimulation }
    expect("c1 cancel ends it", model.loadingSimulation, false)
    Tool.testRunner = nil

    // 93, 121, 122, 67: the small rules.
    expect("c1 several critical: count or DEPLOY", [" 3 ", "deploy", "2", ""].map { CriticalRunCheck.matches($0, count: 3) }, [true, true, false, false])
    expect("c1 reason is required", ReasonPrompt.cleaned("  ") ?? "nil", "nil")
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    expect("c1 until tomorrow 7:00", RefreshPause.tomorrow(after: Date(timeIntervalSince1970: 82_800), calendar: utc).timeIntervalSince1970, 111_600.0)
    expect("c1 who waits for a slot", [["vercel", "json"], ["costs", "14"], ["vercel", "cancel", "x"], ["vercel", "status", "x"], ["vercel", "deploy-json", "x"]]
        .map { ToolGate.rank($0).map(String.init) ?? "-" }, ["0", "1", "-", "-", "-"])
}
