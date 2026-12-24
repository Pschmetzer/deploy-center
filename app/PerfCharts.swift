// Deploy Center — Charts in the performance panel: four gauges (memory, load per core, swap, free disk) coloured by
// the guard's own limits, the last hour to 24 hours from the agent's perf/history.jsonl (lib/perf.sh, one line a
// minute), 7 and 30 days from perf/hourly.jsonl, and the biggest consumers as bars. The window of its own is
// app/PerfWindow.swift, the arithmetic app/PerfStats.swift. Read-only, Swift Charts from the SDK.

import Charts
import SwiftUI

/// One biggest group of a minute: ["claude", 5800] in the file.
struct PerfHistoryGroup: Decodable, Equatable {
    let key: String; let mb: Int
    init(key: String, mb: Int) { self.key = key; self.mb = mb }
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        key = try c.decode(String.self); mb = try c.decode(Int.self)
    }
}

/// One biggest process of a minute: ["vitest", 3200, "checks"] in the file.
struct PerfHistoryProc: Decodable, Equatable {
    let name: String; let mb: Int; let group: String
    init(name: String, mb: Int, group: String) { self.name = name; self.mb = mb; self.group = group }
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        name = try c.decode(String.self); mb = try c.decode(Int.self); group = (try? c.decode(String.self)) ?? ""
    }
}

/// The highest readings between two lines (lib/perf.sh perf_peak_note): load per core, swap MB and swap-out MB/min.
struct PerfHistoryPeak: Decodable, Equatable { let l: Double?; let s: Int?; let o: Double? }

/// One minute of perf/history.jsonl. The first seven keys are from the first version; the rest (pressure, swap-out,
/// load, check weight, admit, sessions, peaks, biggest groups and processes) are missing from older lines.
struct PerfHistoryPoint: Decodable, Equatable, Identifiable {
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
    case hour = 60, sixHours = 360, day = 1440, week = 10_080, month = 43_200
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .hour: return L("1 h", "1 Std")
        case .sixHours: return L("6 h", "6 Std")
        case .day: return L("24 h", "24 Std")
        case .week: return L("7 d", "7 T")
        case .month: return L("30 d", "30 T")
        }
    }
    var title: String {
        switch self {
        case .hour: return L("Last 60 minutes", "Letzte 60 Minuten")
        case .sixHours: return L("Last 6 hours", "Letzte 6 Stunden")
        case .day: return L("Last 24 hours", "Letzte 24 Stunden")
        case .week: return L("Last 7 days", "Letzte 7 Tage")
        case .month: return L("Last 30 days", "Letzte 30 Tage")
        }
    }
    /// From the hours (perf/hourly.jsonl); the shorter ones are from the minutes.
    var hourly: Bool { rawValue > 1440 }
    /// 7 and 30 days only when there are hours to draw.
    static func available(hours: Bool) -> [PerfRange] { allCases.filter { hours || !$0.hourly } }
    /// The stored choice, or an hour when it cannot be drawn (any more).
    static func stored(_ raw: Int, hours: Bool) -> PerfRange {
        PerfRange(rawValue: raw).flatMap { available(hours: hours).contains($0) ? $0 : nil } ?? .hour
    }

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

    /// The swap gauge. Little free swap is normal (macOS adds swap files as needed; with none, `freeMB` is nil):
    /// full only when swap is in use, little is free and the Mac's level is red too. Pure.
    static func swap(_ s: PerfStatus) -> PerfTone {
        let short = s.swap.usedMB > 0 && (s.swap.freeMB.map { $0 < 256 } ?? false)
        if short && s.level == "red" { return .red }
        let big = s.swap.usedMB >= (s.limits?.maxSwapUsedMB ?? 3072)
        return big || (short && (s.swap.swapoutMBPerMin ?? 0) >= 1) ? .yellow : .green
    }
}

/// The four gauges in one row.
struct PerfGauges: View {
    let s: PerfStatus
    @ObservedObject private var perf = PerfMonitor.shared
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor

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
        out.append((L("Swap", "Swap"), total > 0 ? min(1, Double(s.swap.usedMB) / total) : 0, PerfText.gb(s.swap.usedMB), PerfTone.swap(s)))
        if perf.replay == nil, let c = perf.cpuCelsius {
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
                    // The bar's color alone says how full; in words when the Mac asks for that.
                    if withoutColor { Text(t.3.text).font(.caption2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(t.0): \(t.2), \(t.3.text)")
            }
        }
    }
}

/// Something that happened, drawn as a line over the charts and named in the legend below them.
enum PerfMarkKind: String, CaseIterable {
    case deploy, speedRound, session, gate, ended, quit, docker, restart
    var color: Color {
        switch self {
        case .deploy: return .gray
        case .speedRound: return .purple
        case .session: return .teal
        case .gate: return .orange
        case .ended: return .red
        case .quit: return .pink
        case .docker: return .blue
        case .restart: return .primary
        }
    }
    /// The symbol tells the kinds apart without colour.
    var symbol: String {
        switch self {
        case .deploy: return "paperplane.fill"
        case .speedRound: return "bolt.fill"
        case .session: return "terminal.fill"
        case .gate: return "hourglass"
        case .ended: return "xmark.octagon.fill"
        case .quit: return "pause.circle.fill"
        case .docker: return "shippingbox.fill"
        case .restart: return "power"
        }
    }
    var dash: [CGFloat] {
        switch self {
        case .deploy, .restart: return []
        case .speedRound: return [4, 2]
        case .session: return [1, 2]
        case .gate: return [6, 2]
        case .ended: return [2, 2]
        case .quit: return [6, 2, 1, 2]
        case .docker: return [3, 1]
        }
    }
    /// One of them, in "what ran then".
    var name: String {
        switch self {
        case .deploy: return L("Deploy ended", "Deploy beendet")
        case .speedRound: return L("Speed round ended", "Speed-Runde beendet")
        case .session: return L("Session started", "Sitzung gestartet")
        case .gate: return L("Gate closed", "Bremse zu")
        case .ended: return L("Process ended", "Prozess beendet")
        case .quit: return L("Paused or quit", "Pausiert oder beendet")
        case .docker: return L("Docker stopped", "Docker gestoppt")
        case .restart: return L("Mac restarted", "Mac neu gestartet")
        }
    }
    func text(_ n: Int) -> String {
        switch self {
        case .deploy: return L("\(plural(n, "deploy", "deploys")) ended", "\(plural(n, "Deploy", "Deploys")) beendet")
        case .speedRound: return L("\(plural(n, "speed round", "speed rounds")) ended", "\(plural(n, "Speed-Runde", "Speed-Runden")) beendet")
        case .session: return L("\(plural(n, "session", "sessions")) started (only those still running)",
                                "\(plural(n, "Sitzung", "Sitzungen")) gestartet (nur noch laufende)")
        case .gate: return L("gate closed for 3 minutes or more: \(uiInt(n))×", "Bremse 3 Minuten oder länger zu: \(uiInt(n))×")
        case .ended: return L("\(plural(n, "process", "processes")) ended", "\(plural(n, "Prozess", "Prozesse")) beendet")
        case .quit: return L("\(plural(n, "app or check", "apps or checks")) paused or quit", "\(plural(n, "App oder Check", "Apps oder Checks")) pausiert oder beendet")
        case .docker: return L("\(plural(n, "Docker stack", "Docker stacks")) stopped", "\(plural(n, "Docker-Stack", "Docker-Stacks")) gestoppt")
        case .restart: return L("Mac restarted (the last time)", "Mac neu gestartet (das letzte Mal)")
        }
    }
}

struct PerfMark: Identifiable, Equatable {
    let kind: PerfMarkKind
    let date: Date
    /// What it was ("shop live"), already masked for demo mode.
    var detail = ""
    /// Its place in the list: several processes can end in the same second.
    var nr = 0
    var id: String { "\(nr)|\(kind.rawValue)|\(date.timeIntervalSince1970)|\(detail)" }
}

/// Everything the panel and the window draw for one range, read off the main thread.
struct PerfLoaded: Equatable {
    var from = Date.distantPast
    var to = Date.distantPast
    /// Every line of the range (the table, the export, the sums); hours for 7 and 30 days.
    var raw: [PerfHistoryPoint] = []
    /// At most PerfRange.maxPoints of them, for the line charts.
    var points: [PerfHistoryPoint] = []
    /// All hours known, the running one worked out from the minutes.
    var hours: [PerfHour] = []
    var marks: [PerfMark] = []
    /// While the load brake was paused by hand (the last pause).
    var brake: ClosedRange<Date>?
    var domain: ClosedRange<Date> { from...max(from, to) }
    func visible(_ k: PerfMarkKind) -> [PerfMark] { marks.filter { $0.kind == k && domain.contains($0.date) } }
}

@MainActor
enum PerfLoad {
    static var hourlyFile: URL { PerfHistory.file.deletingLastPathComponent().appendingPathComponent("hourly.jsonl") }
    private static var hoursSeen: (stamp: Date, readable: Bool)?
    /// There is an hour to draw. Looked at again only when the file changed: the pickers ask on every redraw.
    static var hasHours: Bool {
        guard PerfMonitor.shared.replay == nil else { return false }
        guard let m = (try? FileManager.default.attributesOfItem(atPath: hourlyFile.path))?[.modificationDate] as? Date else { return false }
        if let h = hoursSeen, h.stamp == m { return h.readable }
        let ok = !PerfHour.read(hourlyFile).isEmpty
        hoursSeen = (m, ok)
        return ok
    }

    static func load(_ range: PerfRange, now: Date = Date()) async -> PerfLoaded {
        let file = PerfHistory.file, hourly = hourlyFile, dir = file.deletingLastPathComponent()
        let sessions = LocalSessionsMonitor.shared.snapshot?.sessions ?? [], replay = PerfMonitor.shared.replay
        return await Task.detached {
            var d = PerfLoaded()
            d.to = now; d.from = now.addingTimeInterval(-Double(range.rawValue) * 60)
            if let replay {
                // Only what the file holds: this Mac's deploys, logs and hours belong to another time.
                d.hours = PerfHour.from(replay.points)
                d.raw = PerfStats.since(replay.points, d.from); d.points = PerfRange.thin(d.raw)
                d.marks = PerfLogMarks.gate(d.raw)
                for i in d.marks.indices { d.marks[i].nr = i }
                return d
            }
            let day = PerfNames.masked(PerfHistory.read(file, minutes: 1440, now: now))
            d.hours = PerfHour.merged(PerfHour.read(hourly), day)
            d.raw = range.hourly ? d.hours.map(\.point).filter { $0.date >= d.from && $0.date <= now } : PerfStats.since(day, d.from)
            d.points = PerfRange.thin(d.raw)
            let logged = PerfLogMarks.parse(PerfLogMarks.tail(dir.appendingPathComponent("clean.log")), from: d.from)
            let own = PerfLogMarks.relief(ReliefHistory(file: dir.appendingPathComponent("relief-history.json")).records, from: d.from, log: logged)
            d.marks = (marks(from: d.from, range: range, sessions: sessions) + logged + own + (range.hourly ? [] : PerfLogMarks.gate(d.raw))).sorted { $0.date < $1.date }
            for i in d.marks.indices { d.marks[i].nr = i }
            let paused = dir.appendingPathComponent("brake-paused-until")
            d.brake = PerfLogMarks.brake(try? String(contentsOf: paused, encoding: .utf8),
                                         written: (try? FileManager.default.attributesOfItem(atPath: paused.path))?[.modificationDate] as? Date, from: d.from, to: d.to)
            return d
        }.value
    }

    nonisolated static func marks(from: Date, range: PerfRange, sessions: [LocalClaudeSession]) -> [PerfMark] {
        var out = Journal.load(limit: range == .hour ? 100 : 500)
            .filter { $0.at >= from && [.live, .forced, .failed, .preview, .rollback].contains($0.kind) }
            .map { PerfMark(kind: .deploy, date: $0.at, detail: Demo.mask($0.name) + " " + $0.kind.title) }
        // The speed rounds come every few minutes: over days they would cover the chart.
        if !range.hourly { out += PerfHistoryCharts.speedRounds(SpeedStats.entries(from: from), from: from).map { PerfMark(kind: .speedRound, date: $0) } }
        out += sessions.compactMap { s in s.created.map { PerfMark(kind: .session, date: Date(timeIntervalSince1970: $0), detail: Demo.mask(s.title)) } }
        if let b = bootTime() { out.append(PerfMark(kind: .restart, date: b)) }
        return out.filter { $0.date >= from }.sorted { $0.date < $1.date }
    }

    /// When the Mac was started; nil when the kernel does not say.
    nonisolated static func bootTime() -> Date? {
        var tv = timeval(), size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0, tv.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(tv.tv_sec))
    }
}

/// One value over time with its limit, the marks and the pale line of the day before; a hole stays a hole.
struct PerfLineChart: View {
    let title: String
    let data: PerfLoaded
    let value: (PerfHistoryPoint) -> Double?
    var limit: Double?
    let color: Color
    var before: [PerfHistoryPoint] = []
    var large = false
    @Binding var picked: PerfHistoryPoint?
    /// The reading a click stays on.
    @Binding var pinned: PerfHistoryPoint?

    var body: some View {
        let runs = PerfStats.runs(data.points, value), day = data.to.timeIntervalSince(data.from) > 90_000
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(large ? .callout.weight(.medium) : .caption2).foregroundStyle(.secondary)
                Spacer()
                // "What ran there?" for the keyboard and VoiceOver; a click into the chart does the same for one spot.
                Button { pinned = PerfMoment.spike(near: data.to, data.raw, within: .greatestFiniteMagnitude, value) } label: {
                    Image(systemName: "arrow.up.to.line").font(.caption2)
                }
                .buttonStyle(.borderless)
                .help(L("Show the highest peak", "Höchste Spitze zeigen"))
                .accessibilityLabel(L("Show the highest peak: \(title)", "Höchste Spitze zeigen: \(title)"))
            }
            Chart {
                if let b = data.brake {
                    RectangleMark(xStart: .value(L("Time", "Zeit"), b.lowerBound), xEnd: .value(L("Time", "Zeit"), b.upperBound)).foregroundStyle(PerfHatch.style)
                }
                markLines
                line(PerfStats.runs(before, value), name: "before", color: color.opacity(0.35))
                line(runs, name: "now", color: color)
                if let l = limit {
                    RuleMark(y: .value(L("Limit", "Grenze"), l)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if large, let p = picked { RuleMark(x: .value(L("Time", "Zeit"), p.date)).foregroundStyle(.secondary) }
                if let p = pinned, let v = value(p) {
                    PointMark(x: .value(L("Time", "Zeit"), p.date), y: .value(title, v)).foregroundStyle(.primary).symbolSize(large ? 60 : 30)
                }
            }
            .chartXScale(domain: data.domain)
            .chartXAxis(large ? .automatic : .hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: large ? 4 : 2)) { _ in
                if large { AxisGridLine() }
                AxisValueLabel().font(.system(size: large ? 10 : 8))
            } }
            .chartPlotStyle { $0.clipped() }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc): picked = point(at: loc, proxy, geo)
                            case .ended: picked = nil
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { loc in
                            guard let d = date(at: loc, proxy, geo) else { return }
                            let near = max(Double(PerfStats.limit(data.points)), data.to.timeIntervalSince(data.from) / 60)
                            let hit = PerfMoment.spike(near: d, data.raw, within: near, value)
                            pinned = hit == pinned ? nil : hit
                        }
                }
            }
            .frame(height: large ? 130 : 46)
            .accessibilityLabel(title)
            .accessibilityValue(PerfChartDescriptor.summary(runs, limit: limit, day: day))
            .accessibilityChartDescriptor(PerfChartDescriptor(title: title, runs: runs, limit: limit, day: day))
        }
    }

    @ChartContentBuilder private var markLines: some ChartContent {
        ForEach(data.marks) { m in
            RuleMark(x: .value(L("Time", "Zeit"), m.date)).foregroundStyle(m.kind.color.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: m.kind.dash))
        }
    }

    @ChartContentBuilder private func line(_ runs: [PerfStats.Run], name: String, color: Color) -> some ChartContent {
        ForEach(runs) { run in
            if run.samples.count == 1, let s = run.samples.first {
                PointMark(x: .value(L("Time", "Zeit"), s.date), y: .value(title, s.value)).foregroundStyle(color).symbolSize(8)
            } else {
                ForEach(run.samples) { s in
                    LineMark(x: .value(L("Time", "Zeit"), s.date), y: .value(title, s.value), series: .value(L("Stretch", "Abschnitt"), "\(name)\(run.id)"))
                        .foregroundStyle(color).interpolationMethod(.monotone)
                }
            }
        }
    }

    private func date(at loc: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) -> Date? {
        guard let plot = proxy.plotFrame else { return nil }
        return proxy.value(atX: loc.x - geo[plot].origin.x)
    }

    /// The reading under the pointer; nil over a hole.
    private func point(at loc: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) -> PerfHistoryPoint? {
        guard let d = date(at: loc, proxy, geo),
              let p = data.points.min(by: { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }),
              abs(p.date.timeIntervalSince(d)) <= Double(PerfStats.limit(data.points)) else { return nil }
        return p
    }
}

/// The level over time as a coloured strip; blank where nothing was measured.
struct PerfLevelBand: View {
    let points: [PerfHistoryPoint]
    let domain: ClosedRange<Date>
    var body: some View {
        Chart(PerfStats.stretches(points)) { s in
            RectangleMark(xStart: .value("", s.from), xEnd: .value("", s.to), yStart: .value("", 0), yEnd: .value("", 1))
                .foregroundStyle(PerfHistoryCharts.bandColor(s.level))
        }
        .chartXScale(domain: domain).chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: 0...1)
        .chartPlotStyle { $0.clipped() }
        .frame(height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
        .accessibilityLabel(L("Level over time: green, yellow or red", "Stufe im Zeitverlauf: grün, gelb oder rot"))
        .accessibilityValue(PerfHistoryCharts.bandSummary(points))
    }
}

/// What the lines over the charts are, one entry per kind that is there.
struct PerfMarkLegend: View {
    let data: PerfLoaded
    var body: some View {
        ForEach(PerfMarkKind.allCases.filter { !data.visible($0).isEmpty }, id: \.rawValue) { k in
            Label { Text(k.text(data.visible(k).count)).foregroundStyle(.secondary) } icon: { Image(systemName: k.symbol).foregroundStyle(k.color) }
                .font(.caption2)
        }
        if data.brake != nil {
            Text(L("Hatched: the load brake was paused", "Schraffiert: die Lastbremse war pausiert")).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The range in the panel: the level strip and four small line charts with the limits as dashed lines.
struct PerfHistoryCharts: View {
    let s: PerfStatus
    @State private var data = PerfLoaded()
    @AppStorage("perfRange") private var rangeRaw = PerfRange.hour.rawValue
    @AppStorage("perfCompare") private var compare = PerfCompare.off
    /// The minute under the pointer on the charts (its time and what filled the Mac then).
    @State private var picked: PerfHistoryPoint?
    @State private var pinned: PerfHistoryPoint?
    @Environment(\.openWindow) private var openWindow
    private var range: PerfRange { PerfRange.stored(rangeRaw, hours: PerfLoad.hasHours) }

    nonisolated static func speedRounds(_ entries: [SpeedJournalEntry], from: Date) -> [Date] {
        entries.filter { $0.text?.hasPrefix("round done") ?? false }.map { Date(timeIntervalSince1970: $0.at) }.filter { $0 >= from }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(range.title).font(.subheadline.weight(.semibold))
                Button { openWindow(id: "performance"); NSApp.activate(ignoringOtherApps: true) } label: { Image(systemName: "macwindow") }
                    .buttonStyle(.borderless).help(L("Open the performance window (⌥⌘P)", "Leistungsfenster öffnen (⌥⌘P)"))
                    .accessibilityLabel(L("Open the performance window", "Leistungsfenster öffnen"))
                Spacer()
                PerfRangePicker(rangeRaw: $rangeRaw)
            }
            if data.points.count < 2 {
                Text(L("The history fills in once the agent runs (deploys perf install --yes).",
                       "Der Verlauf füllt sich, sobald der Agent läuft (deploys perf install --yes)."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                PerfLevelBand(points: data.raw, domain: data.domain)
                if let p = picked {
                    Text(Self.pickedText(p, day: range.hourly)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                PerfMarkLegend(data: data)
                PerfChartGrid(s: s, data: data, compare: compare, minutes: range.rawValue, large: false, picked: $picked, pinned: $pinned)
                if let p = pinned { PerfMomentView(point: p, marks: data.marks, hourly: range.hourly) { pinned = nil } }
            }
        }
        .task(id: "\(s.time)-\(range.rawValue)-\(PerfMonitor.shared.replay != nil)-\(Demo.on)") {
            let d = await PerfLoad.load(range, now: PerfMonitor.shared.now)
            guard !Task.isCancelled else { return }
            data = d; picked = nil
            if let p = pinned, !d.raw.contains(p) { pinned = nil }
        }
    }

    static func bandColor(_ lvl: String?) -> Color {
        switch lvl { case "green": return .green; case "yellow": return .orange; case "red": return .red; default: return .gray.opacity(0.5) }
    }

    /// "Yellow 12 min, red 3 min"; a hole counts for nothing.
    static func bandSummary(_ pts: [PerfHistoryPoint]) -> String {
        guard pts.count >= 2 else { return "" }
        let y = PerfStats.minutes(pts, level: "yellow"), r = PerfStats.minutes(pts, level: "red")
        return L("Yellow \(y) min, red \(r) min", "Gelb \(y) Min., rot \(r) Min.")
    }

    static func pickedText(_ p: PerfHistoryPoint, day: Bool = false) -> String {
        var t = day ? uiDate(p.date, date: .abbreviated, time: .shortened) : uiTime(p.date)
        if let l = p.peakLoad ?? p.lpc { t += " · " + L("load", "Last") + " \(decimal(l))/" + L("core", "Kern") }
        if let sw = p.peakSwapGB { t += " · " + L("swap", "Swap") + " \(decimal(sw)) GB" }
        if let c = p.cause { t += " · " + c }
        return t
    }
}

/// 1 h, 6 h, 24 h, and 7 and 30 days once there are hours.
struct PerfRangePicker: View {
    @Binding var rangeRaw: Int
    var body: some View {
        let list = PerfRange.available(hours: PerfLoad.hasHours)
        Picker("", selection: Binding(get: { PerfRange.stored(rangeRaw, hours: PerfLoad.hasHours).rawValue }, set: { rangeRaw = $0 })) {
            ForEach(list) { Text($0.label).tag($0.rawValue) }
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: CGFloat(list.count) * 50)
        .accessibilityLabel(L("Time range", "Zeitraum"))
    }
}

/// The four line charts, small in the panel and large in the window.
struct PerfChartGrid: View {
    let s: PerfStatus
    let data: PerfLoaded
    let compare: PerfCompare
    let minutes: Int
    let large: Bool
    @Binding var picked: PerfHistoryPoint?
    @Binding var pinned: PerfHistoryPoint?

    var body: some View {
        let before = compare.fits(minutes: minutes) ? PerfStats.compare(data.hours, compare, from: data.from, to: data.to) : []
        if compare != .off {
            Text(before.isEmpty ? L("No figures to compare with yet.", "Noch keine Werte zum Vergleichen.") : L("Pale line: ", "Blasse Linie: ") + compare.label + L(", the peak of each hour", ", die Spitze jeder Stunde"))
                .font(.caption2).foregroundStyle(.secondary)
        }
        Grid(horizontalSpacing: large ? 20 : 12, verticalSpacing: large ? 14 : 8) {
            GridRow {
                chart(L("Load per core (peak)", "Last pro Kern (Spitze)"), before, { $0.peakLoad }, limit: s.limits?.maxLoadPerCore ?? 1, .blue)
                chart(L("Swap GB (peak)", "Swap GB (Spitze)"), before, { $0.peakSwapGB }, limit: Double(s.limits?.maxSwapUsedMB ?? 3072) / 1024, .purple)
            }
            GridRow {
                chart(L("Free memory %", "Freier Speicher %"), before, { $0.free }, limit: nil, .green)
                chart(L("Heavy checks", "Schwere Checks"), before, { $0.checks.map(Double.init) }, limit: Double(s.checks.cap), .orange)
            }
        }
    }

    private func chart(_ title: String, _ before: [PerfHistoryPoint], _ value: @escaping (PerfHistoryPoint) -> Double?, limit: Double?, _ color: Color) -> some View {
        PerfLineChart(title: title, data: data, value: value, limit: limit, color: color, before: before, large: large, picked: $picked, pinned: $pinned)
    }
}

/// The biggest consumers as horizontal bars (GB).
struct PerfConsumerBars: View {
    let s: PerfStatus
    var body: some View {
        let groups = Array(s.groups.filter { $0.key != "other" }.prefix(5))
        Chart(groups, id: \.key) { g in
            BarMark(x: .value("GB", Double(g.mb) / 1024), y: .value(L("Group", "Gruppe"), g.title))
                .foregroundStyle(Color.accentColor.gradient)
                .annotation(position: .trailing) { Text(PerfText.gb(g.mb)).font(.caption2).foregroundStyle(.secondary) }
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.caption) } }
        .frame(height: CGFloat(max(1, groups.count)) * 22)
    }
}
