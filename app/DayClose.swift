// Deploy Center — "Today" card at the top of the history figures: what went live today and what failed, by project,
// with a button that copies it as text. From the journal; read-only.

import SwiftUI
import AppKit

enum DayClose {
    struct Day: Equatable { var live: [String]; var failed: [String] }

    /// Project names (each once, in order of first appearance) that went live or failed on the day of `now`. Pure.
    static func day(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> Day {
        let today = JournalStats.outcomes(list).filter { calendar.isDate($0.at, inSameDayAs: now) }.sorted { $0.at < $1.at }
        func names(_ kinds: [JournalEntry.Kind]) -> [String] {
            var seen = Set<String>(), out: [String] = []
            for e in today where kinds.contains(e.kind) && seen.insert(e.name).inserted { out.append(e.name) }
            return out
        }
        return Day(live: names([.live, .rollback, .forced]), failed: names([.failed]))
    }

    static func text(_ d: Day, mask: (String) -> String = { $0 }) -> String {
        func join(_ l: [String]) -> String { l.isEmpty ? L("none", "keine") : l.map(mask).joined(separator: ", ") }
        return L("Live today: ", "Heute live: ") + join(d.live) + "\n" + L("Failed today: ", "Heute gescheitert: ") + join(d.failed)
    }
}

struct DayCloseCard: View {
    let entries: [JournalEntry]
    var body: some View {
        let d = DayClose.day(entries)
        let text = DayClose.text(d, mask: { Demo.mask($0) })
        GroupBox {
            HStack(alignment: .top) {
                Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                CopyButton(title: L("Copy", "Kopieren")) { text }
            }.padding(4)
        } label: { Text(L("Today", "Heute")).bold() }
        .accessibilityElement(children: .contain)
    }
}
