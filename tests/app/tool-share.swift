// ToolShare: the same read asked twice starts one process.
import Foundation

@MainActor func suite_tool_share() {
    expect("share: the changed list", ToolShare.shareable(["changed", "--json"], stdin: nil), true)
    expect("share: a host's list", ToolShare.shareable(["vercel", "json"], stdin: nil), true)
    expect("share: never a write", ToolShare.shareable(["prs", "run", "--yes"], stdin: nil), false)
    expect("share: not with another flag", ToolShare.shareable(["providers", "--enable", "--json"], stdin: nil), false)
    expect("share: vercel status is a read", ToolShare.changes(["vercel", "status"], stdin: nil), false)
    expect("share: render status is a read", ToolShare.changes(["render", "status"], stdin: nil), false)
    expect("share: --version is a read", ToolShare.changes(["--version"], stdin: nil), false)
    expect("share: a text command changes", ToolShare.changes(["ignore", "web"], stdin: nil), true)

    let share = ToolShare()
    nonisolated(unsafe) var starts = 0
    let count = NSLock()
    let work: @Sendable () async throws -> Data = {
        count.lock(); starts += 1; count.unlock()
        try await Task.sleep(nanoseconds: 300_000_000)
        return Data("ok".utf8)
    }
    let both: [String] = waitFor {
        async let a = share.join("k", work)
        async let b = share.join("k", work)
        return [(try? await a), (try? await b)].map { $0.map { String(decoding: $0, as: UTF8.self) } ?? "error" }
    }
    expect("share: both get the answer", both, ["ok", "ok"])
    expect("share: one process", starts, 1)

    let after: Bool = waitFor {
        let first = Task { try await share.join("k", work) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        share.outdate()
        let second = try? await share.join("k", work)
        let kept = try? await first.value
        return kept != nil && second != nil
    }
    expect("share: after a change a new one starts", after && starts == 3, true)

    let cancelled: Bool = waitFor {
        let a = Task { try await share.join("c", work) }
        let b = Task { try await share.join("c", work) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        a.cancel()
        var left = false
        do { _ = try await a.value } catch { left = error is CancellationError }
        let kept = try? await b.value
        return left && kept != nil
    }
    expect("share: one caller leaves, the other keeps the answer", cancelled, true)
}
