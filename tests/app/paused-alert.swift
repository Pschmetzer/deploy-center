// A project that was just paused is said once, also on your own channels. All names are made up.

import Foundation

private final class ChannelCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var notices: [String] { lock.lock(); defer { lock.unlock() }; return list.filter { $0.first == "notify" }.map { $0.last ?? "" } }
}

@MainActor func suite_paused_alert() {
    func spin(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    func row(_ name: String, paused: Bool) -> Item {
        var i = Item(id: name, name: name, detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        i.paused = paused
        return i
    }
    expect("paused: a new row says nothing", Store.newlyPaused(old: [], fresh: [row("shop-a", paused: true)]).count, 0)
    expect("paused: an already paused row says nothing",
           Store.newlyPaused(old: [row("shop-a", paused: true)], fresh: [row("shop-a", paused: true)]).count, 0)

    let calls = ChannelCalls()
    Tool.testRunner = { args in calls.add(args); return Data() }
    defer { Tool.testRunner = nil }
    let st = Store()
    st.merge(.vercel, [row("shop-a", paused: false), row("shop-b", paused: false)])
    st.merge(.vercel, [row("shop-a", paused: true), row("shop-b", paused: true)])
    let said = st.messages.first
    expect("paused: one message for both, as a failure",
           said.map { !$0.ok && $0.text.contains("shop-a") && $0.text.contains("shop-b") } ?? false, true)
    expect("paused: the message opens the first row", said?.project ?? "", "vercel/shop-a")
    st.merge(.vercel, [row("shop-a", paused: true), row("shop-b", paused: true)])
    spin(0.3)
    expect("paused: your channels hear it once", calls.notices.count, 1)
    expect("paused: with both names", calls.notices.first.map { $0.contains("shop-a") && $0.contains("shop-b") } ?? false, true)
}
