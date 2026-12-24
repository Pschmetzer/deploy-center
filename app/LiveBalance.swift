// Deploy Center — Under "Everything is live": when the last deploy went out and how many did today, from the journal.

import SwiftUI

enum LiveBalance {
    /// Nil while the journal knows of no deploy. Pure.
    static func line(_ entries: [JournalEntry], now: Date = Date(), calendar: Calendar = .current, ago: (Date) -> String) -> String? {
        let live = entries.filter { !$0.isHousekeeping && ($0.result == "live" || $0.result == "forced") && $0.at <= now }
        guard let last = live.map(\.at).max() else { return nil }
        let today = live.filter { calendar.isDate($0.at, inSameDayAs: now) }.count
        return L("Last deploy \(ago(last))", "Letzter Deploy \(ago(last))")
            + " · " + (today == 0 ? L("none today", "heute keiner") : L("\(today) today", "heute \(today)"))
    }
}

struct LiveBalanceNote: View {
    @State private var text: String?

    var body: some View {
        Group {
            if let text { Text(text).font(.caption).foregroundStyle(.secondary) }
        }
        .alwaysThere()
        .task {
            let entries = await Task.detached(priority: .utility) { Journal.load(limit: 500) }.value
            text = LiveBalance.line(entries, ago: { Row.ago($0) })
        }
    }
}
