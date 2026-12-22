// Deploy Center — Charts in the performance panel: four gauges (memory, load per core, swap, free disk) coloured by
// the guard's own limits, the last 60 minutes from the agent's perf/history.jsonl (lib/perf.sh, one line a minute,
// 24 hours kept), and the biggest consumers as bars. Read-only, Swift Charts from the SDK.

import Charts
import SwiftUI

/// One biggest group of a minute: ["claude", 5800] in the file.
struct PerfHistoryGroup: Decodable, Equatable {
    let key: String; let mb: Int
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        key = try c.decode(String.self); mb = try c.decode(Int.self)
    }
}

/// One biggest process of a minute: ["vitest", 3200, "checks"] in the file.
struct PerfHistoryProc: Decodable, Equatable {
    let name: String; let mb: Int; let group: String
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        name = try c.decode(String.self); mb = try c.decode(Int.self); group = (try? c.decode(String.self)) ?? ""
    }
}

/// The highest readings between two lines (lib/perf.sh perf_peak_note): load per core, swap MB and swap-out MB/min.
struct PerfHistoryPeak: Decodable, Equatable { let l: Double?; let s: Int?; let o: Double? }

/// One minute of perf/history.jsonl. The first seven keys are from the first version; the rest (pressure, swap-out,
/// load, check weight, admit, sessions, peaks, biggest groups and processes) are missing from older lines.
struct PerfHistoryPoint: Decodable, Identifiable {
    let t: Int
    let lvl: String?
    let lpc: Double?
    let swap: Int?
    let free: Double?
    let checks: Int?
    let disk: Double?
    var pr: Int? = nil
    var so: Double? = nil
    var l1: Double? = nil
    var w: Double? = nil
    var adm: Int? = nil
    var ses: Int? = nil
    var pk: PerfHistoryPeak? = nil
    var g: [PerfHistoryGroup]? = nil
    var top: [PerfHistoryProc]? = nil
    var id: Int { t }
    var date: Date { Date(timeIntervalSince1970: Double(t)) }
    /// The peak of the minute when there is one, else the reading itself: what a chart of "the worst of the minute" draws.
    var peakLoad: Double? { pk?.l.map { max($0, lpc ?? 0) } ?? lpc }
    var peakSwapGB: Double? { (pk?.s.map { max($0, swap ?? 0) } ?? swap).map { Double($0) / 1024 } }
    /// What filled the Mac in this minute, in one line ("Claude Code sessions 5.8 GB · vitest 3.2 GB"), or nil for an old line.
    var cause: String? {
        let parts = (top ?? []).prefix(2).map { "\($0.name) \(PerfText.gb($0.mb))" }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Which stretch the charts show, and how many points one chart draws at most (a minute a point for an hour, the
/// worst minute of each bucket beyond that, so a spike is not thinned away).
enum PerfRange: Int, CaseIterable, Identifiable {
    case hour = 60, sixHours = 360, day = 1440
    var id: Int { rawValue }
    var label: String { self == .hour ? L("1 h", "1 Std") : (self == .sixHours ? L("6 h", "6 Std") : L("24 h", "24 Std")) }

    static let maxPoints = 240
    /// At most `maxPoints` points; each bucket keeps its busiest minute (highest load), so peaks survive.
    nonisolated static func thin(_ pts: [PerfHistoryPoint], maxPoints: Int = PerfRange.maxPoints) -> [PerfHistoryPoint] {
        guard pts.count > maxPoints, maxPoints > 0 else { return pts }
        let size = Int((Double(pts.count) / Double(maxPoints)).rounded(.up))
        return stride(from: 0, to: pts.count, by: size).compactMap { i in
            pts[i..<min(i + size, pts.count)].max { ($0.peakLoad ?? 0) < ($1.peakLoad ?? 0) }
        }
    }
}

@MainActor
enum PerfHistory {
    static var file: URL { PerfMonitor.agentFile.deletingLastPathComponent().appendingPathComponent("history.jsonl") }

    /// The points of the last <minutes> minutes (the file's tail is enough: one line a minute).
    static func load(minutes: Int = 60, file: URL? = nil, now: Date = Date()) -> [PerfHistoryPoint] {
        read(file ?? PerfHistory.file, minutes: minutes, now: now)
    }

    /// The same off the main thread; reads only the end of the file (a line is well under 1024 bytes).
    nonisolated static func read(_ file: URL, minutes: Int, now: Date = Date()) -> [PerfHistoryPoint] {
        guard let h = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size - min(size, UInt64(minutes * 2 * 1024)))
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
    @AppStorage("perfRange") private var rangeRaw = PerfRange.hour.rawValue
    /// The minute under the pointer on the charts (its time and what filled the Mac then).
    @State private var picked: PerfHistoryPoint?
    private var range: PerfRange { PerfRange(rawValue: rangeRaw) ?? .hour }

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
            HStack {
                Text(range == .hour ? L("Last 60 minutes", "Letzte 60 Minuten")
                                    : (range == .sixHours ? L("Last 6 hours", "Letzte 6 Stunden") : L("Last 24 hours", "Letzte 24 Stunden")))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("", selection: $rangeRaw) { ForEach(PerfRange.allCases) { Text($0.label).tag($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                    .accessibilityLabel(L("Time range", "Zeitraum"))
            }
            if points.count >= 2 { levelBand }
            if let p = picked {
                Text(Self.pickedText(p)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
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
                        mini(L("Load per core (peak)", "Last pro Kern (Spitze)"), { $0.peakLoad }, limit: s.limits?.maxLoadPerCore ?? 1, .blue)
                        mini(L("Swap GB (peak)", "Swap GB (Spitze)"), { $0.peakSwapGB }, limit: Double(s.limits?.maxSwapUsedMB ?? 3072) / 1024, .purple)
                    }
                    GridRow {
                        mini(L("Free memory %", "Freier Speicher %"), \.free, limit: nil, .green)
                        mini(L("Heavy checks", "Schwere Checks"), { $0.checks.map(Double.init) }, limit: Double(s.checks.cap), .orange)
                    }
                }
            }
        }
        .task(id: "\(s.time)-\(rangeRaw)") {
            let file = PerfHistory.file
            let minutes = range.rawValue
            let all = await Task.detached { PerfHistory.read(file, minutes: minutes) }.value
            points = PerfRange.thin(all)
            picked = nil
            let from = Date().addingTimeInterval(-Double(minutes) * 60)
            // Read off the main thread too: this runs at every perf sample.
            let recent = await Task.detached { Journal.load(limit: minutes > 60 ? 500 : 100) }.value
            guard !Task.isCancelled else { return }
            deploys = recent.filter { $0.at >= from && [.live, .forced, .failed, .preview, .rollback].contains($0.kind) }.map(\.at)
            let speed = await Task.detached { SpeedStats.entries(from: from) }.value
            guard !Task.isCancelled else { return }
            rounds = Self.speedRounds(speed, from: from)
            sessions = (LocalSessionsMonitor.shared.snapshot?.sessions ?? [])
                .compactMap { $0.created.map { Date(timeIntervalSince1970: $0) } }.filter { $0 >= from }
        }
    }

    /// The level of every minute as a coloured strip (green, yellow, red, grey for unknown): the day at a glance.
    private var levelBand: some View {
        Chart {
            ForEach(Array(points.enumerated()), id: \.element.id) { i, p in
                let end = i + 1 < points.count ? points[i + 1].date : p.date.addingTimeInterval(60)
                RectangleMark(xStart: .value("", p.date), xEnd: .value("", end), yStart: .value("", 0), yEnd: .value("", 1))
                    .foregroundStyle(Self.bandColor(p.lvl))
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: 0...1)
        .frame(height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
        .accessibilityLabel(L("Level over time: green, yellow or red", "Stufe im Zeitverlauf: grün, gelb oder rot"))
        .accessibilityValue(Self.bandSummary(points))
    }

    static func bandColor(_ lvl: String?) -> Color {
        switch lvl { case "green": return .green; case "yellow": return .orange; case "red": return .red; default: return .gray.opacity(0.5) }
    }

    /// "Yellow 12 min, red 3 min" over the drawn points (each point stands for a minute or a bucket of them).
    static func bandSummary(_ pts: [PerfHistoryPoint]) -> String {
        guard pts.count >= 2 else { return "" }
        var secs: [String: Double] = [:]
        for (i, p) in pts.enumerated() where i + 1 < pts.count { secs[p.lvl ?? "unknown", default: 0] += Double(pts[i + 1].t - p.t) }
        func m(_ k: String) -> Int { Int(((secs[k] ?? 0) / 60).rounded()) }
        return L("Yellow \(m("yellow")) min, red \(m("red")) min", "Gelb \(m("yellow")) Min., rot \(m("red")) Min.")
    }

    static func pickedText(_ p: PerfHistoryPoint) -> String {
        let time = p.date.formatted(date: .omitted, time: .shortened)
        var t = "\(time) · " + L("load", "Last") + " \(decimal(p.peakLoad ?? p.lpc ?? 0))/" + L("core", "Kern")
        if let sw = p.peakSwapGB { t += " · " + L("swap", "Swap") + " \(decimal(sw)) GB" }
        if let c = p.cause { t += " · " + c }
        return t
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
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                guard let plot = proxy.plotFrame, let d: Date = proxy.value(atX: loc.x - geo[plot].origin.x) else { return }
                                picked = points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
                            case .ended: picked = nil
                            }
                        }
                }
            }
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
