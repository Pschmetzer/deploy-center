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

    /// The newest build went live right after a failed one.
    var afterFailure = false
    /// Days between the newest build and the one before it (live or failed); nil with fewer than two.
    var gapDays: Int? = nil

    /// Why the last build may have been slow, from the history only (IDEEN-NACHTRAG 16): a cold build cache after a
    /// failed build or a long pause. nil when the history shows no such thing; it is a hint, not a finding.
    var slowHint: String? {
        if afterFailure { return L("It came right after a failed build: the build cache may have been cold.", "Er kam direkt nach einem fehlgeschlagenen Build: der Build-Cache war womöglich kalt.") }
        if let g = gapDays, g >= 7 { return L("The build before it was \(g) days earlier: the build cache may have expired.", "Der Build davor lag \(g) Tage zurück: der Build-Cache ist womöglich abgelaufen.") }
        return nil
    }

    var share: Double { total > 0 ? Double(failed) / Double(total) : 0 }
    /// Worth a bar: at least three builds known and one failed.
    var showsBar: Bool { total >= 3 && failed > 0 }

    /// One record per "platform/name", from the journal list (any order).
    nonisolated static func table(_ list: [JournalEntry], window: Int = 10) -> [String: RowRecord] {
        var by: [String: [JournalEntry]] = [:]
        // "forced": went live with a reason given for a closed window, so a success like "live".
        for e in list where ["live", "forced", "failed"].contains(e.result) { by["\(e.platform)/\(e.name)", default: []].append(e) }
        return by.mapValues { es in
            let s = es.sorted { $0.at < $1.at }
            let w = s.suffix(window)
            var streak: [JournalEntry] = []
            for e in s.reversed() { if e.result == "failed" { streak.append(e) } else { break } }
            let first = streak.last
            var r = RowRecord(failed: w.filter { $0.result == "failed" }.count, total: w.count,
                              redSince: first?.at, redSha: first?.sha, redCount: streak.count)
            if s.count >= 2 {
                let last = s[s.count - 1], before = s[s.count - 2]
                r.afterFailure = last.result != "failed" && before.result == "failed"
                r.gapDays = Int(last.at.timeIntervalSince(before.at) / 86_400)
            }
            return r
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
