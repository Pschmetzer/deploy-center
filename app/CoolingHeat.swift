// Deploy Center — How many minutes a day macOS called the Mac "serious" or "critical" (it slows down then), from
// perf/thermal.jsonl, with the share of the measured time. A day nobody measured is a gap, not 0 minutes.

import Charts
import SwiftUI

struct CoolingDay: Equatable, Identifiable {
    let day: Date
    var measured: Double = 0    // minutes
    var serious: Double = 0
    var critical: Double = 0
    var id: Date { day }
    var hot: Double { serious + critical }
    /// 0...1 of the measured time; nil when nothing was measured.
    var share: Double? { measured > 0 ? hot / measured : nil }
}

enum CoolingHeat {
    /// The log keeps at least this many days.
    static let days = 7
    /// Further apart than this, two readings have a hole between them (battery and heat stretch the beat to some minutes).
    static let hole = 300

    /// The last seven days, oldest first, today last. A reading counts until the next one, or a minute before a hole.
    static func perDay(_ samples: [CoolingSample], now: Date, calendar: Calendar = .current) -> [CoolingDay] {
        let today = calendar.startOfDay(for: now)
        var out = (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { CoolingDay(day: $0) }
        guard let first = out.first?.day else { return [] }
        let from = Int(first.timeIntervalSince1970), to = Int(now.timeIntervalSince1970)
        let s = samples.filter { $0.t >= from && $0.t <= to }.sorted { $0.t < $1.t }
        var at = 0
        for (i, x) in s.enumerated() {
            let date = Date(timeIntervalSince1970: TimeInterval(x.t))
            while at + 1 < out.count, date >= out[at + 1].day { at += 1 }
            let gap = i + 1 < s.count ? s[i + 1].t - x.t : 60
            let minutes = Double(gap <= hole ? gap : 60) / 60
            out[at].measured += minutes
            if x.st == 2 { out[at].serious += minutes } else if x.st >= 3 { out[at].critical += minutes }
        }
        return out
    }

    /// "Today 12 of 340 measured minutes throttled (3.5 %)"
    static func todayText(_ d: CoolingDay?) -> String {
        guard let d, let share = d.share else { return L("Nothing measured today yet.", "Heute noch nichts gemessen.") }
        let hot = Int(d.hot.rounded()), all = Int(d.measured.rounded()), pct = decimal(share * 100)
        return L("Today \(hot) of \(all) measured minutes throttled (\(pct) %)", "Heute \(hot) von \(all) gemessenen Minuten gedrosselt (\(pct) %)")
    }
    /// The same for all days with a reading.
    static func weekText(_ days: [CoolingDay]) -> String? {
        let known = days.filter { $0.measured > 0 }
        guard known.count > 1 else { return nil }
        let hot = known.reduce(0) { $0 + $1.hot }, all = known.reduce(0) { $0 + $1.measured }
        return L("\(known.count) measured days: \(Int(hot.rounded())) min, \(decimal(hot / all * 100)) % of the time",
                 "\(known.count) gemessene Tage: \(Int(hot.rounded())) min, \(decimal(hot / all * 100)) % der Zeit")
    }
}

struct CoolingHeatView: View {
    let days: [CoolingDay]
    private struct Bar: Identifiable { let day: Date; let kind: String; let minutes: Double; var id: String { "\(day.timeIntervalSince1970)|\(kind)" } }

    private var serious: String { L("serious", "ernst") }
    private var critical: String { L("critical", "kritisch") }
    private var bars: [Bar] {
        days.filter { $0.measured > 0 }.flatMap { d in
            [Bar(day: d.day, kind: serious, minutes: d.serious), Bar(day: d.day, kind: critical, minutes: d.critical)]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Slowed down by heat", "Durch Hitze gedrosselt")).font(.caption.weight(.semibold))
            Text(CoolingHeat.todayText(days.last)).font(.caption)
            if let w = CoolingHeat.weekText(days) { Text(w).font(.caption).foregroundStyle(.secondary) }
            // Bars only when there is something to see; the sentences above say the zero.
            if days.contains(where: { $0.hot > 0 }), let first = days.first?.day, let last = days.last?.day {
                Chart(bars) { b in
                    BarMark(x: .value(L("Day", "Tag"), b.day, unit: .day), y: .value(L("Minutes", "Minuten"), b.minutes))
                        .foregroundStyle(by: .value(L("State", "Zustand"), b.kind))
                }
                .chartForegroundStyleScale(domain: [serious, critical], range: [Color.orange, Color.red])
                .chartXScale(domain: first...last.addingTimeInterval(86_400))
                .frame(height: 80)
                .accessibilityLabel(L("Minutes slowed down by heat, per day", "Durch Hitze gedrosselte Minuten pro Tag"))
                .accessibilityValue(days.filter { $0.measured > 0 }.map { uiDate($0.day) + ": \(Int($0.hot.rounded())) min" }.joined(separator: ", "))
                if days.contains(where: { $0.measured == 0 }) {
                    Text(L("Days without a reading stay empty.", "Tage ohne Messung bleiben leer.")).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
