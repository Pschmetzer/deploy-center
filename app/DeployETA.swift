// Deploy Center — "About 4 min": how long the deploy asked about will take, from each project's median build time in the
// journal (the same numbers as `deploys eta`, lib/x-eta.sh). Shown in the deploy question; an estimate, never a promise.

import Foundation

enum DeployETA {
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
    static func note(_ items: [Item], medians: [String: Double]) -> String {
        let keys = items.map { "\($0.platform.cli)/\($0.name)" }
        guard let e = estimate(keys, medians: medians) else { return "" }
        if keys.count == 1 { return L("\n\nThe build takes about \(minutes(e.parallel)) (its median).", "\n\nDer Build dauert etwa \(minutes(e.parallel)) (sein Median).") }
        return L("\n\nAbout \(minutes(e.parallel)) when they build at once (one after the other: \(minutes(e.sequential))).",
                 "\n\nEtwa \(minutes(e.parallel)), wenn sie gleichzeitig bauen (nacheinander: \(minutes(e.sequential))).")
    }
}
