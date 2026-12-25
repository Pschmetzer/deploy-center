// Reading a platform's list: the newest read wins, one empty answer is not believed (two in a row are),
// and a platform switched off meanwhile gets no rows back. The script is a fake. All names are made up.

import Foundation

/// Answers `deploys vercel json` only when the test says so; the calls are numbered from 1.
private final class HeldReads: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var count = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func ask() async throws -> Data {
        try await withCheckedThrowingContinuation { c in lock.lock(); count += 1; waiting[count] = c; lock.unlock() }
    }
    private func take(_ n: Int) -> CheckedContinuation<Data, Error>? { lock.lock(); defer { lock.unlock() }; return waiting.removeValue(forKey: n) }
    func answer(_ n: Int, _ names: [String]) {
        let rows = names.map { #"{"name":"\#($0)","auto":false,"deployable":true}"# }
        take(n)?.resume(returning: Data("[\(rows.joined(separator: ","))]".utf8))
    }
    func fail(_ n: Int) { take(n)?.resume(throwing: ToolError(message: "made-up hiccup")) }
}

@MainActor func suite_store_read() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    let reads = HeldReads()
    Tool.testRunner = { args in
        guard args == ["vercel", "json"] else { throw ToolError(message: "not in this test") }
        return try await reads.ask()
    }
    defer { Tool.testRunner = nil }

    var ended = 0
    let st = Store()
    st.providers = ProviderInfo.builtIn
    func rows() -> String { (st.items[.vercel] ?? []).map(\.id).joined(separator: ",") }

    // Two reads overlap and the older one answers last. Staged with `read` itself: through `load` it depends on
    // which of two waiting callers runs first whether the older read asks the script at all.
    func read(gen: Int) { st.loadGeneration[.vercel] = gen; Task { await st.read(.vercel, gen: gen); ended += 1 } }
    st.items[.vercel] = [item(named: "old")]
    read(gen: 1)
    spin { reads.calls == 1 }
    read(gen: 2)
    spin { reads.calls == 2 }
    expect("read: both reads ask the script", reads.calls, 2)
    reads.answer(2, ["newest"])
    spin { ended == 1 }
    expect("read: the newer answer is taken", rows(), "newest")
    reads.answer(1, ["late"])
    spin { ended == 2 }
    expect("read: an older answer that comes later changes nothing", rows(), "newest")
    expect("read: nothing is loading any more", st.loading.contains(.vercel), false)

    // One read with this answer (nil: it fails).
    func read(_ names: [String]?) {
        let n = reads.calls + 1, done = ended + 1
        Task { await st.load(.vercel); ended += 1 }
        spin { reads.calls == n }
        if let names { reads.answer(n, names) } else { reads.fail(n) }
        spin { ended == done }
    }
    read([])
    expect("read: one empty answer keeps the list", rows(), "newest")
    expect("read: and says why it may be old", st.lastLoadError[.vercel] != nil, true)
    read([])
    expect("read: a second empty answer in a row is believed", rows(), "")
    expect("read: with no error left", st.lastLoadError[.vercel] == nil, true)

    st.items[.vercel] = [item(named: "kept")]
    read([])
    read(nil)
    read([])
    expect("read: a failure in between starts the count anew", rows(), "kept")
    read(["kept"])
    read([])
    expect("read: so does a full answer", rows(), "kept")

    // Switched off in Settings while the read runs: its rows do not come back.
    let n = reads.calls + 1, done = ended + 1
    Task { await st.load(.vercel); ended += 1 }
    spin { reads.calls == n }
    st.providers = ProviderInfo.withOff(ProviderInfo.builtIn, off: ["vercel"])
    st.items[.vercel] = []
    reads.answer(n, ["ghost"])
    spin { ended == done }
    expect("read: a switched-off platform gets no rows", rows(), "")
}
