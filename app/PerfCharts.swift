// Deploy Center — Charts in the performance panel: four gauges (memory, load per core, swap, free disk) coloured by
// the guard's own limits, the last 60 minutes from the agent's perf/history.jsonl (lib/perf.sh, one line a minute,
// 24 hours kept), and the biggest consumers as bars. Read-only, Swift Charts from the SDK.

import Charts
import SwiftUI

/// One minute of perf/history.jsonl.
struct PerfHistoryPoint: Decodable, Identifiable {
    let t: Int
    let lvl: String?
    let lpc: Double?
    let swap: Int?
    let free: Double?
    let checks: Int?
    let disk: Double?
    var id: Int { t }
    var date: Date { Date(timeIntervalSince1970: Double(t)) }
}

@MainActor
enum PerfHistory {
    static var file: URL { PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("history.jsonl") }

    /// The points of the last <minutes> minutes (the file's tail is enough: one line a minute).
    static func load(minutes: Int = 60, file: URL? = nil, now: Date = Date()) -> [PerfHistoryPoint] {
        read(file ?? PerfHistory.file, minutes: minutes, now: now)
    }

    /// The same off the main thread; reads only the end of the file (a line is well under 512 bytes).
    nonisolated static func read(_ file: URL, minutes: Int, now: Date = Date()) -> [PerfHistoryPoint] {
        guard let h = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size - min(size, UInt64(minutes * 2 * 512)))
        guard let data = try? h.readToEnd() else { return [] }
        let cut = Int(now.timeIntervalSince1970) - minutes * 60
        let dec = JSONDecoder()
        // A line cut off at the start does not decode and is dropped.
        return data.split(separator: UInt8(ascii: "\n")).suffix(minutes * 2).compactMap { line in
            try? dec.decode(PerfHistoryPoint.self, from: Data(line))
        }.filter { $0.t >= cut }
    }
}

enum PerfTone {
    case green, yellow, red
    var color: Color { self == .green ? .green : (self == .yellow ? .orange : .red) }
    var text: String { self == .green ? L("OK", "OK") : (self == .yellow ? L("busy", "knapp") : L("full", "voll")) }
}

/// The four gauges in one row.
struct PerfGauges: View {
    let s: PerfStatus
    @ObservedObject private var perf = PerfMonitor.shared

    private var tiles: [(String, Double, String, PerfTone)] {
        var out: [(String, Double, String, PerfTone)] = []
        let lim = s.limits
        if let free = s.memory?.freePct {
            let p = s.pressure?.level ?? 1
            out.append((L("Memory", "Speicher"), (100 - free) / 100, "\(Int(100 - free)) %", p >= 4 ? .red : (p >= 2 || (s.memoryTight ?? false) ? .yellow : .green)))
        }
        let maxL = lim?.maxLoadPerCore ?? 1, redL = lim?.redLoadPerCore ?? 4
        out.append((L("Load/core", "Last/Kern"), min(1, s.load.perCore / redL), decimal(s.load.perCore),
                    s.load.perCore >= redL ? .red : (s.load.perCore >= maxL ? .yellow : .green)))
        let total = Double(s.swap.totalMB ?? max(1, s.swap.usedMB + (s.swap.freeMB ?? 0)))
        let maxS = Double(lim?.maxSwapUsedMB ?? 3072)
        out.append((L("Swap", "Swap"), total > 0 ? min(1, Double(s.swap.usedMB) / total) : 0, PerfText.gb(s.swap.usedMB),
                    (s.swap.freeMB ?? 1) < 256 ? .red : (Double(s.swap.usedMB) >= maxS ? .yellow : .green)))
        if let c = perf.cpuCelsius {
            // Coloured by macOS's thermal state, not by degrees: Apple silicon runs at 90 °C under normal load.
            let t = perf.thermalState
            out.append((L("CPU temp", "CPU-Temp"), min(1, c / 110), String(format: "%.0f °C", c),
                        t == .serious || t == .critical ? .red : (t == .fair ? .yellow : .green)))
        }
        if let d = s.disk?.freeGB {
            let minD = Double(lim?.minFreeDiskGB ?? 100)
            out.append((L("Disk free", "Platte frei"), min(1, d / max(1, minD * 3)), decimal(d, 0) + " GB",
                        d < minD / 2 ? .red : (d < minD ? .yellow : .green)))
        }
        return out
    }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(tiles, id: \.0) { t in
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.0).font(.caption2).foregroundStyle(.secondary)
                    Text(t.2).font(.callout.monospacedDigit().weight(.semibold))
                    Gauge(value: t.1) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity).tint(t.3.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(t.0): \(t.2), \(t.3.text)")
            }
        }
    }
}

/// The last 60 minutes, four small line charts with the limits as dashed lines.
struct PerfHistoryCharts: View {
    let s: PerfStatus
    @State private var points: [PerfHistoryPoint] = []
    /// When deploys of the last hour ended (this Mac's history).
    @State private var deploys: [Date] = []
    /// When speed rounds of the last hour ended, and when the sessions still running were started.
    @State private var rounds: [Date] = []
    @State private var sessions: [Date] = []

    /// Only inside the drawn span, so a marker never stretches the axis.
    private func inSpan(_ dates: [Date]) -> [Date] {
        guard let a = points.first?.date, let b = points.last?.date else { return [] }
        return Set(dates.filter { $0 >= a && $0 <= b }).sorted()
    }

    static func speedRounds(_ entries: [SpeedJournalEntry], from: Date) -> [Date] {
        entries.filter { $0.text?.hasPrefix("round done") ?? false }.map { Date(timeIntervalSince1970: $0.at) }.filter { $0 >= from }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Last 60 minutes", "Letzte 60 Minuten")).font(.subheadline.weight(.semibold))
            if !deploys.isEmpty {
                Text(deploys.count == 1 ? L("Grey line: 1 deploy ended", "Graue Linie: 1 Deploy beendet")
                                        : L("Grey lines: \(deploys.count) deploys ended", "Graue Linien: \(deploys.count) Deploys beendet"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !rounds.isEmpty {
                Text(L("Purple dashes: \(plural(rounds.count, "speed round", "speed rounds")) ended",
                       "Lila gestrichelt: \(plural(rounds.count, "Speed-Runde", "Speed-Runden")) beendet"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !sessions.isEmpty {
                Text(L("Teal dots: \(plural(sessions.count, "session", "sessions")) started (only those still running)",
                       "Türkis gepunktet: \(plural(sessions.count, "Sitzung", "Sitzungen")) gestartet (nur noch laufende)"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if points.count < 2 {
                Text(L("The history fills in once the agent runs (deploys perf install --yes).",
                       "Der Verlauf füllt sich, sobald der Agent läuft (deploys perf install --yes)."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Grid(horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        mini(L("Load per core", "Last pro Kern"), \.lpc, limit: s.limits?.maxLoadPerCore ?? 1, .blue)
                        mini(L("Swap GB", "Swap GB"), { $0.swap.map { Double($0) / 1024 } }, limit: Double(s.limits?.maxSwapUsedMB ?? 3072) / 1024, .purple)
                    }
                    GridRow {
                        mini(L("Free memory %", "Freier Speicher %"), \.free, limit: nil, .green)
                        mini(L("Heavy checks", "Schwere Checks"), { $0.checks.map(Double.init) }, limit: Double(s.checks.cap), .orange)
                    }
                }
            }
        }
        .task(id: s.time) {
            let file = PerfHistory.file
            points = await Task.detached { PerfHistory.read(file, minutes: 60) }.value
            let from = Date().addingTimeInterval(-3600)
            // Read off the main thread too: this runs at every perf sample.
            let recent = await Task.detached { Journal.load(limit: 100) }.value
            guard !Task.isCancelled else { return }
            deploys = recent.filter { $0.at >= from && [.live, .forced, .failed, .preview, .rollback].contains($0.kind) }.map(\.at)
            let speed = await Task.detached { SpeedStats.entries(from: from) }.value
            guard !Task.isCancelled else { return }
            rounds = Self.speedRounds(speed, from: from)
            sessions = (LocalSessionsMonitor.shared.snapshot?.sessions ?? [])
                .compactMap { $0.created.map { Date(timeIntervalSince1970: $0) } }.filter { $0 >= from }
        }
    }

    private func mini(_ title: String, _ value: @escaping (PerfHistoryPoint) -> Double?, limit: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Chart {
                ForEach(inSpan(deploys), id: \.self) { d in
                    RuleMark(x: .value(L("Deploy", "Deploy"), d)).foregroundStyle(.gray.opacity(0.5))
                }
                ForEach(inSpan(rounds), id: \.self) { d in
                    RuleMark(x: .value(L("Speed round", "Speed-Runde"), d)).foregroundStyle(.purple.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 2]))
                }
                ForEach(inSpan(sessions), id: \.self) { d in
                    RuleMark(x: .value(L("Session start", "Sitzungsstart"), d)).foregroundStyle(.teal.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [1, 2]))
                }
                ForEach(points) { p in
                    if let v = value(p) { LineMark(x: .value(L("Time", "Zeit"), p.date), y: .value(title, v)).foregroundStyle(color).interpolationMethod(.monotone) }
                }
                if let l = limit {
                    RuleMark(y: .value(L("Limit", "Grenze"), l)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 2)) { _ in AxisValueLabel().font(.system(size: 8)) } }
            .frame(height: 46)
        }
    }

    private func mini(_ title: String, _ key: KeyPath<PerfHistoryPoint, Double?>, limit: Double?, _ color: Color) -> some View {
        mini(title, { $0[keyPath: key] }, limit: limit, color)
    }
}

/// The biggest consumers as horizontal bars (GB).
struct PerfConsumerBars: View {
    let s: PerfStatus
    var body: some View {
        let groups = Array(s.groups.filter { $0.key != "other" }.prefix(5))
        Chart(groups, id: \.key) { g in
            BarMark(x: .value("GB", Double(g.mb) / 1024), y: .value(L("Group", "Gruppe"), "\(g.label) (\(g.count))"))
                .foregroundStyle(Color.accentColor.gradient)
                .annotation(position: .trailing) { Text(PerfText.gb(g.mb)).font(.caption2).foregroundStyle(.secondary) }
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.caption) } }
        .frame(height: CGFloat(max(1, groups.count)) * 22)
    }
}
