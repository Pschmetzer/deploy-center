// Deploy Center — two more figures from the journal alone: the run of clean deploys and the days since the last
// failure (backlog: Erfolgsserie), and how long builds take per project, p50 and p95 (backlog: Build-Zeit-Verteilung).

import SwiftUI

extension JournalStats {
    /// Builds only: no pull request merge, no start that was refused because the project was starting already.
    nonisolated static func builds(_ list: [JournalEntry]) -> [JournalEntry] {
        outcomes(list).filter { !isPRMerge($0) && !isLockRefusal($0) }
    }

    struct CleanRun: Equatable {
        /// Good deploys (live or forced) since the last failed or rolled back one, newest first counted.
        let streak: Int
        /// Whole days from the last failed build to `now`; nil when the history holds no failure.
        let daysSinceFailure: Int?
    }

    /// The run of clean deploys ending now and the days since the last failure; nil without any deploy.
    nonisolated static func cleanRun(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> CleanRun? {
        let o = builds(list).filter { $0.at <= now }.sorted { $0.at > $1.at }
        guard !o.isEmpty else { return nil }
        var streak = 0
        for e in o {
            if e.kind == .live || e.kind == .forced { streak += 1 } else { break }
        }
        var days: Int? = nil
        if let f = o.first(where: { $0.kind == .failed }) {
            let a = calendar.startOfDay(for: f.at), b = calendar.startOfDay(for: now)
            days = max(0, calendar.dateComponents([.day], from: a, to: b).day ?? 0)
        }
        return CleanRun(streak: streak, daysSinceFailure: days)
    }

    /// One line for the history: "12 clean deploys in a row · 5 days since the last failure". Nil when there is nothing to say.
    nonisolated static func cleanRunLine(_ run: CleanRun?) -> String? {
        guard let run else { return nil }
        var parts: [String] = []
        if run.streak > 0 {
            parts.append(L("\(run.streak) clean \(run.streak == 1 ? "deploy" : "deploys") in a row", "\(run.streak) saubere Deploys in Folge"))
        }
        if let d = run.daysSinceFailure {
            parts.append(d == 0 ? L("a failure today", "heute ein Fehlschlag") : L("\(d) \(d == 1 ? "day" : "days") since the last failure", "\(d) \(d == 1 ? "Tag" : "Tage") seit dem letzten Fehlschlag"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The value at percentile `p` (0...1) of the numbers, nearest rank; nil for none.
    nonisolated static func percentile(_ v: [Double], _ p: Double) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        let rank = Int((p * Double(s.count)).rounded(.up))
        return s[min(s.count - 1, max(0, rank - 1))]
    }

    struct BuildSpread: Equatable { let key: String; let name: String; let count: Int; let p50: Double; let p95: Double }

    /// Per project: the build times of good deploys (live, with a duration) as p50 and p95; only projects with
    /// at least `minimum` of them (a p95 of three builds says nothing), slowest p95 first.
    nonisolated static func buildSpread(_ list: [JournalEntry], minimum: Int = 5) -> [BuildSpread] {
        var by: [String: [JournalEntry]] = [:]
        for e in list where e.kind == .live && (e.seconds ?? 0) > 0 && !isPRMerge(e) { by["\(e.platform)/\(e.name)", default: []].append(e) }
        var out: [BuildSpread] = []
        for (k, es) in by {
            let s = es.compactMap(\.seconds)
            guard s.count >= minimum, let a = percentile(s, 0.5), let b = percentile(s, 0.95) else { continue }
            out.append(BuildSpread(key: k, name: es[0].name, count: s.count, p50: a, p95: b))
        }
        return out.sorted { $0.p95 != $1.p95 ? $0.p95 > $1.p95 : $0.key < $1.key }
    }
}

/// A small chart: per project a bar to the p50 inside a lighter one to the p95, scaled to the slowest p95.
struct BuildSpreadChart: View {
    let spread: [JournalStats.BuildSpread]
    private let width: CGFloat = 180

    var body: some View {
        let top = max(1, spread.map(\.p95).max() ?? 1)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(spread.prefix(8), id: \.key) { r in
                HStack(spacing: 8) {
                    Text(Demo.mask(r.name)).font(.callout).lineLimit(1).frame(width: 130, alignment: .leading)
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.25)).frame(width: max(2, width * CGFloat(r.p95 / top)), height: 10)
                        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor).frame(width: max(2, width * CGFloat(r.p50 / top)), height: 10)
                    }.frame(width: width, alignment: .leading)
                    Text("\(label(r.p50)) / \(label(r.p95))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("\(Demo.mask(r.name)): median \(label(r.p50)), slowest 5 % from \(label(r.p95)), \(r.count) builds",
                                      "\(Demo.mask(r.name)): Median \(label(r.p50)), langsamste 5 % ab \(label(r.p95)), \(r.count) Builds"))
            }
            Text(L("Dark bar: median (p50). Light bar: p95, the slowest 5 % start here.", "Dunkler Balken: Median (p50). Heller Balken: p95, ab hier beginnen die langsamsten 5 %."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func label(_ s: Double) -> String {
        s < 60 ? "\(Int(s.rounded())) s" : "\(Int(s) / 60):\(String(format: "%02d", Int(s) % 60))"
    }
}
