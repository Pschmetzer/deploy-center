// Deploy Center — How long the ticked builds usually take, in the footer before the deploy click (IDEEN-19 9).
// From the build times this Mac has seen (`Store.usualMinutes`); nothing is started or measured here.

import Foundation

enum TickedBuild {
    /// "usual build: 2–4 min · no time for 1 project"; nil when none of the ticked projects has a time.
    static func text(_ minutes: [Int?]) -> String? {
        let known = minutes.compactMap { $0 }
        guard let lo = known.min(), let hi = known.max() else { return nil }
        var t = lo == hi ? L("usual build: \(lo) min", "üblicher Build: \(lo) min")
                         : L("usual build: \(lo)–\(hi) min", "üblicher Build: \(lo)–\(hi) min")
        let missing = minutes.count - known.count
        if missing > 0 {
            t += missing == 1 ? L(" · no time for 1 project", " · für 1 Projekt keine Zeit")
                              : L(" · no time for \(missing) projects", " · für \(missing) Projekte keine Zeit")
        }
        return t
    }
}
