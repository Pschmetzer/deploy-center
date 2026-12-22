// Deploy Center — What the performance charts work out from the history: stretches without a hole, minutes per level,
// the week heat map, the line of the day before, the groups over time, the filter of the table and the export.
// Logic only (no SwiftUI, no main actor), so the tests run it with made-up lines (tests/app/perf-stats.swift).

import Foundation

/// One hour: worked out from the minutes, or a line of perf/hourly.jsonl (`PerfHour.read`).
struct PerfHour: Equatable, Identifiable {
    let t: Int                    // start of the hour, epoch seconds
    var minutes: Int              // how many minutes were measured
    var yellow: Int
    var red: Int
    var load: Double? = nil       // mean load per core
    var loadPeak: Double? = nil
    var swapPeak: Int? = nil      // MB
    var freeMin: Double? = nil    // %
    var checksPeak: Int? = nil
    var g: [PerfHistoryGroup]? = nil   // mean MB of the biggest groups
    var id: Int { t }

    /// A line of perf/hourly.jsonl, with the short keys of history.jsonl (docs/PERF.md): t, n minutes measured, y and r
    /// minutes yellow and red, lpc mean load per core, pk {l, s} peaks, swap, free lowest %, checks, g. A line without
    /// t, n, y or r is not one of these and is left out.
    private struct Line: Decodable {
        let t: Int; let n: Int; let y: Int; let r: Int
        let lpc: Double?; let pk: PerfHistoryPeak?; let swap: Int?; let free: Double?; let checks: Int?; let g: [PerfHistoryGroup]?
        var hour: PerfHour {
            PerfHour(t: t, minutes: n, yellow: y, red: r, load: lpc, loadPeak: pk?.l ?? lpc, swapPeak: pk?.s ?? swap, freeMin: free, checksPeak: checks, g: g)
        }
    }
    static func parse(_ data: Data) -> [PerfHour] {
        let dec = JSONDecoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { (try? dec.decode(Line.self, from: Data($0)))?.hour }.sorted { $0.t < $1.t }
    }
    static func read(_ file: URL) -> [PerfHour] { (try? Data(contentsOf: file)).map(parse) ?? [] }

    /// The minutes of history.jsonl, put together per hour. A minute without a level counts as measured, not as green.
    static func from(_ points: [PerfHistoryPoint]) -> [PerfHour] {
        Dictionary(grouping: points) { $0.t - $0.t % 3600 }.map { t, pts in
            let loads = pts.compactMap(\.lpc), named = pts.compactMap(\.g)
            var mb: [String: Int] = [:]
            for g in named.joined() { mb[g.key, default: 0] += g.mb }
            let groups = mb.map { PerfHistoryGroup(key: $0.key, mb: $0.value / named.count) }.sorted { ($0.mb, $0.key) > ($1.mb, $1.key) }
            return PerfHour(t: t, minutes: min(60, pts.count), yellow: pts.filter { $0.lvl == "yellow" }.count, red: pts.filter { $0.lvl == "red" }.count,
                            load: loads.isEmpty ? nil : loads.reduce(0, +) / Double(loads.count), loadPeak: pts.compactMap(\.peakLoad).max(),
                            swapPeak: pts.compactMap { p in p.pk?.s.map { max($0, p.swap ?? 0) } ?? p.swap }.max(),
                            freeMin: pts.compactMap(\.free).min(), checksPeak: pts.compactMap(\.checks).max(),
                            g: groups.isEmpty ? nil : groups)
        }.sorted { $0.t < $1.t }
    }

    /// The hours of the file, and the ones only the minutes know yet (the running hour). Where both have an hour,
    /// the one with more minutes counts.
    static func merged(_ file: [PerfHour], _ points: [PerfHistoryPoint]) -> [PerfHour] {
        var by = Dictionary(file.map { ($0.t, $0) }, uniquingKeysWith: { $0.minutes >= $1.minutes ? $0 : $1 })
        for h in from(points) where (by[h.t]?.minutes ?? 0) < h.minutes { by[h.t] = h }
        return by.values.sorted { $0.t < $1.t }
    }

    /// The hour as a point of the charts, in the middle of its hour, with the worst level it had.
    var point: PerfHistoryPoint {
        PerfHistoryPoint(t: t + 1800, lvl: red > 0 ? "red" : (yellow > 0 ? "yellow" : (minutes > 0 ? "green" : nil)), lpc: loadPeak ?? load,
                         swap: swapPeak, free: freeMin, checks: checksPeak, disk: nil, g: g)
    }
}

/// The pale second line.
enum PerfCompare: String, CaseIterable, Identifiable {
    case off, yesterday, weekday
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return L("No comparison", "Kein Vergleich")
        case .yesterday: return L("Yesterday", "Gestern")
        case .weekday: return L("Same weekday last week", "Gleicher Wochentag, Vorwoche")
        }
    }
    var shift: Int { self == .off ? 0 : (self == .yesterday ? 86_400 : 7 * 86_400) }
    /// A week is compared with the week before; a month with nothing.
    func fits(minutes: Int) -> Bool { self == .off || (minutes < 43_200 && shift >= minutes * 60) }
}

/// One cell of the week heat map: the mean minutes per measured hour.
struct PerfHeatCell: Equatable, Identifiable {
    let weekday: Int   // 1 = Sunday, as Calendar counts
    let hour: Int
    let yellow: Double
    let red: Double
    let hours: Int     // how many hours were measured; 0 = no data, not "quiet"
    var id: Int { weekday * 100 + hour }
}

enum PerfStats {
    struct Sample: Equatable, Identifiable { let date: Date; let value: Double; var id: Date { date } }
    struct Run: Equatable, Identifiable { let id: Int; let samples: [Sample] }
    struct Stretch: Equatable, Identifiable {
        let from: Date; let to: Date; let level: String?
        var id: Date { from }
        var minutes: Double { to.timeIntervalSince(from) / 60 }
    }

    /// From which distance (seconds) two readings have a hole between them: two and a half times the usual distance,
    /// three minutes at least (the agent writes once a minute and may skip one).
    static func limit(_ points: [PerfHistoryPoint]) -> Int { max(180, step(points) * 5 / 2) }

    /// The usual distance between two readings (the median), a minute for a single one.
    static func step(_ points: [PerfHistoryPoint]) -> Int {
        guard points.count > 1 else { return 60 }
        let d = zip(points.dropFirst(), points).map { $0.t - $1.t }.sorted()
        return max(60, d[d.count / 2])
    }

    /// The values as stretches without a hole. A reading without this value is left out, never drawn as 0.
    static func runs(_ points: [PerfHistoryPoint], _ value: (PerfHistoryPoint) -> Double?) -> [Run] {
        let hole = Double(limit(points))
        var out: [[Sample]] = []
        for p in points {
            guard let v = value(p) else { continue }
            let s = Sample(date: p.date, value: v)
            if let last = out.last?.last, s.date.timeIntervalSince(last.date) <= hole { out[out.count - 1].append(s) } else { out.append([s]) }
        }
        return out.enumerated().map { Run(id: $0.offset, samples: $0.element) }
    }

    /// The level over time, equal neighbours joined. Where nothing was measured there is no stretch.
    static func stretches(_ points: [PerfHistoryPoint]) -> [Stretch] {
        let hole = limit(points), usual = step(points)
        var out: [Stretch] = []
        for (i, p) in points.enumerated() {
            let next = i + 1 < points.count ? points[i + 1].t : p.t + usual
            let end = Date(timeIntervalSince1970: Double(next - p.t <= hole ? next : p.t + usual))
            if let last = out.last, last.level == p.lvl, last.to == p.date {
                out[out.count - 1] = Stretch(from: last.from, to: end, level: last.level)
            } else { out.append(Stretch(from: p.date, to: end, level: p.lvl)) }
        }
        return out
    }

    static func minutes(_ points: [PerfHistoryPoint], level: String) -> Int {
        Int(stretches(points).filter { $0.level == level }.reduce(0) { $0 + $1.minutes }.rounded())
    }

    /// The longest time in a row in which no heavy command could start (`adm` 0), in minutes. Nil when no line says.
    static func longestClosed(_ points: [PerfHistoryPoint]) -> Int? {
        guard points.contains(where: { $0.adm != nil }) else { return nil }
        return Int((closed(points).map(\.minutes).max() ?? 0).rounded())
    }
    static func closed(_ points: [PerfHistoryPoint]) -> [Stretch] {
        stretches(points.filter { $0.adm != nil }.map { PerfHistoryPoint(t: $0.t, lvl: $0.adm == 0 ? "closed" : "open", lpc: nil, swap: nil, free: nil, checks: nil, disk: nil) })
            .filter { $0.level == "closed" }
    }

    static func since(_ points: [PerfHistoryPoint], _ from: Date) -> [PerfHistoryPoint] { points.filter { $0.date >= from } }

    /// All 168 cells, Monday or Sunday first as the calendar says.
    static func heat(_ hours: [PerfHour], calendar: Calendar = .current) -> [PerfHeatCell] {
        var sums: [Int: (y: Int, r: Int, n: Int)] = [:]
        for h in hours where h.minutes > 0 {
            let c = calendar.dateComponents([.weekday, .hour], from: Date(timeIntervalSince1970: Double(h.t)))
            let k = (c.weekday ?? 1) * 100 + (c.hour ?? 0), s = sums[k] ?? (0, 0, 0)
            sums[k] = (s.y + h.yellow, s.r + h.red, s.n + 1)
        }
        return weekdays(calendar).flatMap { d in
            (0..<24).map { h in
                let s = sums[d * 100 + h] ?? (0, 0, 0), n = Double(max(1, s.n))
                return PerfHeatCell(weekday: d, hour: h, yellow: Double(s.y) / n, red: Double(s.r) / n, hours: s.n)
            }
        }
    }
    static func weekdays(_ calendar: Calendar) -> [Int] { (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 } }

    /// The hours a day or a week earlier, moved onto the shown time.
    static func compare(_ hours: [PerfHour], _ kind: PerfCompare, from: Date, to: Date) -> [PerfHistoryPoint] {
        guard kind != .off else { return [] }
        // One hour more on both sides, so the line crosses the whole chart.
        let a = Int(from.timeIntervalSince1970) - 3600, b = Int(to.timeIntervalSince1970) + 3600
        return hours.compactMap { h in
            let p = h.point, t = p.t + kind.shift
            guard h.minutes > 0, t >= a, t <= b else { return nil }
            return PerfHistoryPoint(t: t, lvl: p.lvl, lpc: p.lpc, swap: p.swap, free: p.free, checks: p.checks, disk: p.disk)
        }
    }

    struct GroupSample: Equatable, Identifiable { let date: Date; let key: String; let gb: Double; let run: Int; var id: String { "\(run)|\(key)|\(date.timeIntervalSince1970)" } }
    /// The order and with it the colour of every group is fixed, whatever is biggest now.
    static let groupOrder = ["claude", "checks", "dev", "claudeapp", "mcp", "docker", "chrome", "xcode", "other"]
    static func groupLabel(_ key: String) -> String {
        switch key {
        case "claude": return L("Claude Code sessions", "Claude-Code-Sitzungen")
        case "checks": return L("Checks and builds", "Checks und Builds")
        case "dev": return L("Dev servers", "Dev-Server")
        case "claudeapp": return L("Claude app", "Claude-App")
        case "mcp": return L("MCP servers", "MCP-Server")
        case "docker": return L("Docker and VMs", "Docker und VMs")
        case "chrome": return "Chrome"
        case "xcode": return L("Xcode and Swift", "Xcode und Swift")
        default: return L("Other", "Andere")
        }
    }

    /// The groups for a stacked area. A line holds only its four biggest groups: one that is missing there adds
    /// nothing to the stack (the caption says so). Lines without groups are a hole.
    static func groups(_ points: [PerfHistoryPoint]) -> [GroupSample] {
        let with = points.filter { !($0.g ?? []).isEmpty }
        let seen = Set(with.flatMap { ($0.g ?? []).map { groupOrder.contains($0.key) ? $0.key : "other" } })
        let keys = groupOrder.filter(seen.contains), hole = limit(points)
        var out: [GroupSample] = [], run = 0
        for (i, p) in with.enumerated() {
            if i > 0, p.t - with[i - 1].t > hole { run += 1 }
            var mb: [String: Int] = [:]
            for g in p.g ?? [] { mb[groupOrder.contains(g.key) ? g.key : "other", default: 0] += g.mb }
            for k in keys { out.append(GroupSample(date: p.date, key: k, gb: Double(mb[k] ?? 0) / 1024, run: run)) }
        }
        return out
    }

    enum LevelFilter: String, CaseIterable, Identifiable {
        case all, busy, red
        var id: String { rawValue }
        var label: String { self == .all ? L("All levels", "Alle Stufen") : (self == .busy ? L("Yellow and red", "Gelb und rot") : L("Only red", "Nur rot")) }
        func fits(_ lvl: String?) -> Bool { self == .all || lvl == "red" || (self == .busy && lvl == "yellow") }
    }

    /// The rows of the table: the level, and every word of the text in the causes, the groups or the level.
    static func filter(_ points: [PerfHistoryPoint], level: LevelFilter, text: String) -> [PerfHistoryPoint] {
        let words = text.lowercased().split(separator: " ")
        return points.filter { p in
            guard level.fits(p.lvl) else { return false }
            guard !words.isEmpty else { return true }
            var names: [String] = [p.lvl ?? "", levelName(p.lvl)]
            for t in p.top ?? [] { names.append(t.name) }
            for g in p.g ?? [] { names += [g.key, groupLabel(g.key)] }
            let hay = names.joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    static func levelName(_ lvl: String?) -> String {
        switch lvl {
        case "green": return L("green", "grün")
        case "yellow": return L("yellow", "gelb")
        case "red": return L("red", "rot")
        default: return L("unknown", "unbekannt")
        }
    }

    // MARK: Export

    private static let columns = ["time", "level", "load_per_core", "load_per_core_peak", "swap_mb", "swap_mb_peak", "swapout_mb_per_min", "free_memory_pct",
                                  "memory_pressure", "heavy_checks", "check_weight", "heavy_may_start", "claude_sessions", "disk_free_gb", "groups_mb", "biggest_processes_mb"]

    /// The values of one line in the order of `columns`; nil where the line has none.
    private static func values(_ p: PerfHistoryPoint) -> [Any?] {
        let gs = (p.g ?? []).map { "\($0.key)=\($0.mb)" }.joined(separator: ";"), ts = (p.top ?? []).map { "\($0.name)=\($0.mb)" }.joined(separator: ";")
        return [ISO8601DateFormatter().string(from: p.date), p.lvl, p.lpc, p.peakLoad, p.swap, p.pk?.s, p.so, p.free, p.pr, p.checks, p.w, p.adm, p.ses, p.disk,
                gs.isEmpty ? nil : gs, ts.isEmpty ? nil : ts]
    }

    /// An empty field where a sensor gave nothing. A text that a spreadsheet would run as a formula gets a quote in front.
    static func csv(_ points: [PerfHistoryPoint]) -> String {
        func field(_ v: Any?) -> String {
            guard let v else { return "" }
            guard var s = v as? String else { return "\(v)" }
            if let c = s.first, "=+-@".contains(c) { s = "'" + s }
            return s.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        return ([columns.joined(separator: ",")] + points.map { values($0).map(field).joined(separator: ",") }).joined(separator: "\n") + "\n"
    }

    /// The same columns as a list of objects; a missing sensor is a missing key.
    static func json(_ points: [PerfHistoryPoint]) -> Data {
        let rows = points.map { p in
            Dictionary(uniqueKeysWithValues: zip(columns, values(p)).compactMap { k, v in v.map { (k, $0) } })
        }
        return (try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8)
    }
}
