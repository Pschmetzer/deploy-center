// Deploy Center — What the "Mac: …" pill and the menu bar say: the level (or why there is none), where load and swap are
// heading, what weighs most, how old the figures are, the last half hour as a small line, and the charts for VoiceOver.
// The logic is pure and tested (tests/app/perf-health.swift); the pill itself is in app/PerfGuard.swift.

import Accessibility
import AppKit
import SwiftUI

/// The state behind the dot. "Outdated" and "unknown" are not the same: one was measured and is old, the other was read
/// and could not be judged, or was never there.
enum PerfHealth: Equatable {
    case level(PerfLevel)
    case outdated(minutes: Int)
    /// The reading is there but names no level this app knows.
    case unknown
    /// No reading at all so far.
    case missing

    static func of(_ s: PerfStatus?, now: Date = Date()) -> PerfHealth {
        guard let s else { return .missing }
        if PerfMonitor.outdated(s, now: now) { return .outdated(minutes: Int((now.timeIntervalSince1970 - Double(s.time)) / 60)) }
        return PerfLevel(rawValue: s.level).map(PerfHealth.level) ?? .unknown
    }

    var known: PerfLevel? { if case .level(let l) = self { return l }; return nil }

    var text: String {
        switch self {
        case .level(let l): return l.text
        case .outdated(let m): return L("Mac: last reading \(PerfPillText.age(minutes: m)) ago", "Mac: letzte Messung vor \(PerfPillText.age(minutes: m))")
        case .unknown: return L("Mac: level unknown", "Mac: Stufe unbekannt")
        case .missing: return L("Mac: no reading yet", "Mac: noch keine Messung")
        }
    }

    /// Why there is no level; nil when there is one (then the guard's own reasons count).
    var reason: String? {
        switch self {
        case .level: return nil
        case .outdated: return L("Nothing newer came from the agent or the script. deploys perf status shows whether it can measure; deploys perf install --yes starts the agent again.",
                                 "Vom Agenten und vom Skript kam nichts Neueres. deploys perf status zeigt, ob es messen kann; deploys perf install --yes startet den Agenten neu.")
        case .unknown: return L("The last reading came without a level this app knows: part of the measurement failed, or the script is of another version.",
                                "Die letzte Messung kam ohne eine Stufe, die diese App kennt: Ein Teil der Messung schlug fehl, oder das Skript hat eine andere Version.")
        case .missing: return L("deploys perf status gave no figures. Run it in a terminal to see why.",
                                "deploys perf status lieferte keine Werte. Im Terminal ausgeführt sagt es, warum.")
        }
    }
}

/// Where a value is heading: the last five minutes against the twenty before.
enum PerfTrend: Equatable {
    case up, down, flat
    var symbol: String { self == .up ? "arrow.up.right" : (self == .down ? "arrow.down.right" : "arrow.right") }
    var text: String { self == .up ? L("rising", "steigend") : (self == .down ? L("falling", "fallend") : L("steady", "gleichbleibend")) }

    /// Nil without enough readings on both sides. `least` is the change that counts at all; it must also be a fifth of the value before.
    static func of(_ points: [PerfHistoryPoint], now: Date, least: Double, _ value: (PerfHistoryPoint) -> Double?) -> PerfTrend? {
        func mean(_ a: Double, _ b: Double) -> Double? {
            let v = points.filter { let age = now.timeIntervalSince($0.date); return age >= a && age < b }.compactMap(value)
            return v.count >= 3 ? v.reduce(0, +) / Double(v.count) : nil
        }
        guard let new = mean(-60, 300), let old = mean(300, 1500) else { return nil }
        let d = new - old
        return abs(d) < max(least, abs(old) * 0.2) ? .flat : (d > 0 ? .up : .down)
    }
}

/// Process names as the app shows them: the usual tools as they are; any other could be somebody's project, so demo
/// mode gives it a stand-in.
enum PerfNames {
    static let common: Set<String> = [
        "node", "bun", "deno", "npm", "npm exec", "npx", "pnpm", "yarn", "vitest", "jest", "eslint", "tsc", "tsgo", "playwright", "next", "next-server",
        "next-build", "vite", "esbuild", "turbo", "webpack", "claude", "chrome", "google", "google chrome", "chromium", "safari", "firefox", "code", "cursor", "docker",
        "com.docker.backend", "com.docker.virtualization", "com.apple.virtualization.virtualmachine", "orbstack", "colima", "limactl", "qemu", "python", "python3",
        "pytest", "ruby", "java", "gradle", "mvn", "go", "cargo", "rustc", "make", "swift", "swiftc", "swift-frontend", "sourcekit-lsp", "clang", "ld", "xcode",
        "xcodebuild", "simulator", "git", "gh", "bash", "zsh", "sh", "windowserver", "kernel_task", "launchd", "mds", "mds_stores", "mdworker_shared", "backupd",
        "photoanalysisd", "mediaanalysisd", "finder", "postgres", "redis-server", "mysqld", "mongod", "ollama", "deploy center",
    ]
    static func show(_ name: String, demo: Bool = Demo.on) -> String {
        !demo || common.contains(name.lowercased()) ? name : Demo.standIn(name)
    }
    static func masked(_ points: [PerfHistoryPoint], demo: Bool = Demo.on) -> [PerfHistoryPoint] {
        guard demo else { return points }
        return points.map { p in
            var q = p
            q.top = p.top?.map { PerfHistoryProc(name: show($0.name, demo: true), mb: $0.mb, group: $0.group) }
            return q
        }
    }
}

enum PerfPillText {
    static func age(minutes m: Int) -> String {
        m < 60 ? "\(m) min" : (m < 2880 ? "\(m / 60) h" : L("\(m / 1440) days", "\(m / 1440) Tagen"))
    }
    /// How old the reading is, in a few letters.
    static func age(_ time: Int, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince1970) - time)
        return s < 60 ? L("just now", "gerade eben") : L("\(age(minutes: s / 60)) ago", "vor \(age(minutes: s / 60))")
    }

    /// What weighs most while the Mac is busy: under memory pressure the biggest process, else the heaviest check that
    /// runs, else the biggest group. Nil on a quiet Mac.
    static func cause(_ s: PerfStatus, _ level: PerfLevel?, demo: Bool = Demo.on) -> String? {
        guard level == .yellow || level == .red else { return nil }
        let big = s.top.first.map { PerfNames.show($0.name, demo: demo) }
        let check = (s.checks.runs ?? []).max { ($0.weight ?? 0) < ($1.weight ?? 0) }.map { PerfNames.show($0.name, demo: demo) }
        let group = s.groups.first { $0.key != "other" }.map { PerfStats.groupLabel($0.key) }
        let name = (s.memoryTight ?? false) ? big ?? check ?? group : check ?? group ?? big
        return name.map { $0.count > 24 ? $0.prefix(23) + "…" : $0 }
    }

    /// "Mac: busy, vitest".
    static func title(_ h: PerfHealth, _ s: PerfStatus?, demo: Bool = Demo.on) -> String {
        guard let l = h.known, let s, let c = cause(s, l, demo: demo) else { return h.text }
        return h.text + ", " + c
    }

    /// Memory pressure as macOS judges it. "Free %" said little: macOS fills free memory on purpose.
    static func pressure(_ s: PerfStatus) -> String? { PerfMoment.pressure(s.pressure?.level).map { L("memory pressure ", "Speicherdruck ") + $0 } }

    /// The number the menu bar shows instead of the dot.
    static func menuNumber(_ h: PerfHealth, _ s: PerfStatus?) -> String { h.known != nil ? s.map { decimal($0.load.perCore) } ?? "–" : "–" }
}

/// The level as a shape, so it is read without colour: a circle, a triangle, a square; a ring when there is no level.
enum PerfShape {
    static func draw(_ h: PerfHealth, in r: NSRect) {
        guard let l = h.known else {
            let p = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)); p.lineWidth = 1.5
            NSColor.systemGray.setStroke(); p.stroke(); return
        }
        l.color.setFill()
        switch l {
        case .green: NSBezierPath(ovalIn: r).fill()
        case .yellow:
            let p = NSBezierPath()
            p.move(to: NSPoint(x: r.minX, y: r.minY)); p.line(to: NSPoint(x: r.maxX, y: r.minY)); p.line(to: NSPoint(x: r.midX, y: r.maxY)); p.close(); p.fill()
        case .red: NSBezierPath(rect: r).fill()
        }
    }

    static func image(_ h: PerfHealth) -> NSImage {
        let img = NSImage(size: NSSize(width: 9, height: 9), flipped: false) { r in draw(h, in: r.insetBy(dx: 0.5, dy: 0.5)); return true }
        img.isTemplate = false
        img.accessibilityDescription = h.text
        return img
    }
}

/// The peak load of the last half hour, a few points high. The top is the limit or the highest value, whichever is more,
/// so a quiet Mac draws a flat line at the bottom.
struct PerfSparkline: Shape {
    let points: [PerfHistoryPoint]
    let to: Date
    let limit: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let runs = PerfStats.runs(points) { $0.peakLoad }, top = max(limit, runs.flatMap(\.samples).map(\.value).max() ?? 0, 0.1)
        for run in runs {
            for (i, s) in run.samples.enumerated() {
                let x = rect.maxX - rect.width * min(1, max(0, to.timeIntervalSince(s.date) / 1800))
                let p = CGPoint(x: x, y: rect.maxY - rect.height * s.value / top)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        return path
    }
}

/// What VoiceOver's chart reader (Audio Graphs) gets: one series per line, a hole starts a new one.
struct PerfChartDescriptor: AXChartDescriptorRepresentable {
    let title: String
    let runs: [PerfStats.Run]
    let limit: Double?
    let day: Bool

    static func summary(_ runs: [PerfStats.Run], limit: Double?, day: Bool) -> String {
        guard let top = runs.flatMap(\.samples).max(by: { $0.value < $1.value }) else { return L("No figures.", "Keine Werte.") }
        let when = day ? uiDate(top.date, date: .abbreviated, time: .shortened) : uiTime(top.date)
        return L("Highest \(decimal(top.value)) at \(when)", "Höchster Wert \(decimal(top.value)) um \(when)")
            + (limit.map { L(", limit \(decimal($0))", ", Grenze \(decimal($0))") } ?? "")
            + (runs.count > 1 ? ", " + plural(runs.count - 1, L("gap", "Lücke"), L("gaps", "Lücken")) : "") + "."
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let all = runs.flatMap(\.samples)
        // The index keeps the labels unique: two readings can share a clock time.
        let labels = all.enumerated().map { "\($0.offset + 1). " + (day ? uiDate($0.element.date, date: .numeric, time: .shortened) : uiTime($0.element.date)) }
        let x = AXCategoricalDataAxisDescriptor(title: L("Time", "Zeit"), categoryOrder: labels)
        let low = min(0, all.map(\.value).min() ?? 0), high = max(all.map(\.value).max() ?? 1, low + 1)
        let y = AXNumericDataAxisDescriptor(title: title, range: low...high, gridlinePositions: limit.map { [$0] } ?? []) { decimal($0) }
        var series: [AXDataSeriesDescriptor] = [], at = 0
        for run in runs {
            let data = zip(labels[at..<(at + run.samples.count)], run.samples).map { AXDataPoint(x: $0.0, y: $0.1.value) }
            series.append(AXDataSeriesDescriptor(name: title, isContinuous: true, dataPoints: data))
            at += run.samples.count
        }
        return AXChartDescriptor(title: title, summary: Self.summary(runs, limit: limit, day: day), xAxis: x, yAxis: y, additionalAxes: [], series: series)
    }
}

/// The stacked groups for the same reader: one series per group.
struct PerfGroupDescriptor: AXChartDescriptorRepresentable {
    let samples: [PerfStats.GroupSample]
    let day: Bool
    func makeChartDescriptor() -> AXChartDescriptor {
        let dates = Array(Set(samples.map(\.date))).sorted()
        let labels = Dictionary(dates.enumerated().map { ($0.element, "\($0.offset + 1). " + (day ? uiDate($0.element, date: .numeric, time: .shortened) : uiTime($0.element))) }, uniquingKeysWith: { a, _ in a })
        let x = AXCategoricalDataAxisDescriptor(title: L("Time", "Zeit"), categoryOrder: dates.compactMap { labels[$0] })
        let y = AXNumericDataAxisDescriptor(title: "GB", range: 0...max(1, samples.map(\.gb).max() ?? 1), gridlinePositions: []) { decimal($0) + " GB" }
        let series = PerfStats.groupOrder.compactMap { key -> AXDataSeriesDescriptor? in
            let mine = samples.filter { $0.key == key }
            guard !mine.isEmpty else { return nil }
            return AXDataSeriesDescriptor(name: PerfStats.groupLabel(key), isContinuous: true, dataPoints: mine.map { AXDataPoint(x: labels[$0.date] ?? "", y: $0.gb) })
        }
        return AXChartDescriptor(title: L("Memory by group", "Speicher nach Gruppen"), summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: series)
    }
}
