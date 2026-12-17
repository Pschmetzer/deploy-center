// Deploy Center — What the journal says about one project's recent builds (IDEEN-NACHTRAG 45, 47):
// the share that failed (a small bar in the row) and the commit the current red streak began with.
// Read only; nothing is started or changed.

import SwiftUI

struct RowRecord: Equatable {
    /// Of the last `total` builds (live or failed), this many failed.
    let failed: Int, total: Int
    /// The first failed build after the last good one, while the newest build is a failure; nil when it is green.
    let redSince: Date?
    let redSha: String?
    /// How many builds in a row failed since then.
    let redCount: Int

    var share: Double { total > 0 ? Double(failed) / Double(total) : 0 }
    /// Worth a bar: at least three builds known and one failed.
    var showsBar: Bool { total >= 3 && failed > 0 }

    /// One record per "platform/name", from the journal list (any order).
    nonisolated static func table(_ list: [JournalEntry], window: Int = 10) -> [String: RowRecord] {
        var by: [String: [JournalEntry]] = [:]
        for e in list where e.result == "live" || e.result == "failed" { by["\(e.platform)/\(e.name)", default: []].append(e) }
        return by.mapValues { es in
            let s = es.sorted { $0.at < $1.at }
            let w = s.suffix(window)
            var streak: [JournalEntry] = []
            for e in s.reversed() { if e.result == "failed" { streak.append(e) } else { break } }
            let first = streak.last
            return RowRecord(failed: w.filter { $0.result == "failed" }.count, total: w.count,
                             redSince: first?.at, redSha: first?.sha, redCount: streak.count)
        }
    }
}

extension Journal {
    private static var recordCache: (checked: Date, stamp: Date?, table: [String: RowRecord])?
    /// `RowRecord.table` of the file, read again only when it changed (as `lastEndedNow`: every row asks on each redraw).
    static func recordsNow(now: Date = Date()) -> [String: RowRecord] {
        if let c = recordCache, now.timeIntervalSince(c.checked) < 5 { return c.table }
        let s = fileStamp()
        if let c = recordCache, c.stamp == s { recordCache = (now, s, c.table); return c.table }
        let t = RowRecord.table(load(limit: maxEntries))
        recordCache = (now, s, t)
        return t
    }
}

/// A thin bar: the red part is the share of failed builds among the last ones.
struct FailBar: View {
    let record: RowRecord
    var body: some View {
        HStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.25))
                    Capsule().fill(Color.red).frame(width: max(3, g.size.width * record.share))
                }
            }
            .frame(width: 32, height: 4)
            Text("\(record.failed)/\(record.total)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
        }
        .help(L("\(record.failed) of the last \(record.total) builds failed", "\(record.failed) der letzten \(record.total) Builds sind fehlgeschlagen"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(record.failed) of the last \(record.total) builds failed", "\(record.failed) der letzten \(record.total) Builds sind fehlgeschlagen"))
    }
}
