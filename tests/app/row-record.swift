// App tests: the failure bar and "red since" of a row (RowRecord.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_row_record() {
    func e(_ t: Double, _ r: String, sha: String? = nil) -> JournalEntry {
        JournalEntry(at: Date(timeIntervalSince1970: t), platform: "vercel", name: "shop", result: r, seconds: 60, detail: nil, sha: sha)
    }
    let list = [e(5, "failed", sha: "ccc3333"), e(1, "live", sha: "aaa1111"), e(3, "failed", sha: "bbb2222"), e(4, "failed", sha: "ddd4444"),
                e(2, "preview"), e(0, "live")]
    let r = RowRecord.table(list)["vercel/shop"]
    expect("record: counts live and failed only", "\(r?.failed ?? -1)/\(r?.total ?? -1)", "3/5")
    expect("record: red since the first failure after the last good build", r?.redSha ?? "nil", "bbb2222")
    expect("record: three failures in a row", r?.redCount ?? 0, 3)
    expect("record: bar shown", r?.showsBar ?? false, true)
    let green = RowRecord.table([e(1, "failed"), e(2, "live"), e(3, "live")])["vercel/shop"]
    expect("record: green now, no red streak", green?.redSha == nil && green?.redCount == 0, true)
    expect("record: too few builds, no bar", RowRecord.table([e(1, "failed"), e(2, "live")])["vercel/shop"]?.showsBar ?? true, false)
}
