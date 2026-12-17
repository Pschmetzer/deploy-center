// Deploy Center — "About 4 min": how long the deploy asked about will take, from each project's median build time in the
// journal (the same numbers as `deploys eta`, lib/x-eta.sh). Shown in the deploy question; an estimate, never a promise.

import Foundation

enum DeployETA {
    /// The last table and the journal file's modification time it was made from: asking again for an unchanged journal costs no read.
    private static let held = NSLock()
    nonisolated(unsafe) private static var kept: (stamp: Date, medians: [String: Double], spreads: [String: ClosedRange<Double>])?

    /// Medians and spreads from the journal's last 5000 lines. Made again only when the journal file changed.
    static func table() -> (medians: [String: Double], spreads: [String: ClosedRange<Double>]) {
        let stamp = ((try? FileManager.default.attributesOfItem(atPath: Journal.url.path))?[.modificationDate] as? Date) ?? .distantPast
        held.lock(); defer { held.unlock() }
        if let k = kept, k.stamp == stamp, Date().timeIntervalSince(stamp) > 1 { return (k.medians, k.spreads) }
        let entries = Journal.load(limit: 5000)
        let m = medians(entries), sp = spreads(entries)
        kept = (stamp, m, sp)
        return (m, sp)
    }

    /// The median build seconds per project ("vercel/web"), from the live entries of the last `days` days. Pure.
    static func medians(_ entries: [JournalEntry], now: Date = Date(), days: Double = 90) -> [String: Double] {
        let since = now.addingTimeInterval(-days * 86400)
        var by: [String: [Double]] = [:]
        for e in entries where e.result == "live" && e.at >= since {
            guard let s = e.seconds, s > 0 else { continue }
            by["\(e.platform.lowercased())/\(e.name)", default: []].append(s)
        }
        return by.mapValues { v in let s = v.sorted(); return s[(s.count + 1) / 2 - 1] }
    }

    /// The middle half of each project's build times (P25 to P75); only where there are at least 4 of them. Pure.
    static func spreads(_ entries: [JournalEntry], now: Date = Date(), days: Double = 90) -> [String: ClosedRange<Double>] {
        let since = now.addingTimeInterval(-days * 86400)
        var by: [String: [Double]] = [:]
        for e in entries where e.result == "live" && e.at >= since {
            guard let s = e.seconds, s > 0 else { continue }
            by["\(e.platform.lowercased())/\(e.name)", default: []].append(s)
        }
        var out: [String: ClosedRange<Double>] = [:]
        for (key, values) in by where values.count >= 4 {
            let s = values.sorted()
            out[key] = s[(s.count - 1) / 4]...s[(s.count - 1) * 3 / 4]
        }
        return out
    }

    /// One after the other and all at once, in seconds; nil when no project of them has a timed build. A project without
    /// one counts with the median of the others, as `deploys eta` does. Pure.
    static func estimate(_ keys: [String], medians: [String: Double]) -> (sequential: Double, parallel: Double)? {
        let known = keys.compactMap { medians[$0] }
        guard !known.isEmpty else { return nil }
        let all = medians.values.sorted(), fill = all[all.count / 2]
        let each = keys.map { medians[$0] ?? fill }
        return (each.reduce(0, +), each.max() ?? 0)
    }

    static func minutes(_ s: Double) -> String {
        s < 90 ? "\(Int(s.rounded())) s" : L("\(Int((s / 60).rounded())) min", "\(Int((s / 60).rounded())) Min.")
    }

    /// The line under the deploy question ("" when nothing is known). Pure.
    static func note(_ items: [Item], medians: [String: Double], spreads: [String: ClosedRange<Double>] = [:]) -> String {
        let keys = items.map { "\($0.platform.cli)/\($0.name)" }
        guard let e = estimate(keys, medians: medians) else { return "" }
        if keys.count == 1 {
            if let r = spreads[keys[0]], minutes(r.lowerBound) != minutes(r.upperBound) {
                return L("\n\nThe build takes about \(minutes(e.parallel)) (its median; mostly \(minutes(r.lowerBound)) to \(minutes(r.upperBound))).",
                         "\n\nDer Build dauert etwa \(minutes(e.parallel)) (sein Median; meist \(minutes(r.lowerBound)) bis \(minutes(r.upperBound))).")
            }
            return L("\n\nThe build takes about \(minutes(e.parallel)) (its median).", "\n\nDer Build dauert etwa \(minutes(e.parallel)) (sein Median).")
        }
        return L("\n\nAbout \(minutes(e.parallel)) when they build at once (one after the other: \(minutes(e.sequential))).",
                 "\n\nEtwa \(minutes(e.parallel)), wenn sie gleichzeitig bauen (nacheinander: \(minutes(e.sequential))).")
    }
}
