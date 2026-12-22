// App tests: the arithmetic of the performance charts and window (PerfStats.swift). Called from tests/app/main.swift.
import Foundation

/// A made-up minute: t, level and load, the rest only where a test needs it.
func perfPoint(_ t: Int, _ lvl: String? = "green", load: Double? = 0.5, swap: Int? = nil, checks: Int? = nil) -> PerfHistoryPoint {
    PerfHistoryPoint(t: t, lvl: lvl, lpc: load, swap: swap, free: nil, checks: checks, disk: nil)
}

@MainActor func suite_perf_stats() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!; cal.firstWeekday = 2
    let t0 = 1_800_000_000 - 1_800_000_000 % 86_400   // a midnight, UTC

    // --- ranges ---
    expect("perf ranges: no hours, no days", PerfRange.available(hours: false).map(\.rawValue), [60, 360, 1440])
    expect("perf ranges: with hours", PerfRange.available(hours: true).count, 5)
    expect("perf ranges: a stored week without hours falls back", PerfRange.stored(10_080, hours: false).rawValue, 60)
    expect("perf ranges: a stored week with hours", PerfRange.stored(10_080, hours: true).rawValue, 10_080)

    // --- a hole stays a hole, a missing sensor is no 0 ---
    let holed = [0, 60, 120, 1200, 1260].map { perfPoint(t0 + $0) }
    expect("perf runs: split at the hole", PerfStats.runs(holed) { $0.lpc }.map(\.samples.count), [3, 2])
    let missing = [perfPoint(t0), perfPoint(t0 + 60, load: nil), perfPoint(t0 + 120)]
    expect("perf runs: one missing reading is left out", PerfStats.runs(missing) { $0.lpc }.flatMap(\.samples).map(\.value), [0.5, 0.5])
    expect("perf runs: a sensor that never answered draws nothing", PerfStats.runs(missing) { $0.free }.isEmpty, true)
    expect("perf runs: hours are no holes", PerfStats.runs((0..<5).map { perfPoint(t0 + $0 * 3600) }) { $0.lpc }.count, 1)

    // --- levels ---
    let day = [perfPoint(t0, "green"), perfPoint(t0 + 60, "yellow"), perfPoint(t0 + 120, "yellow"), perfPoint(t0 + 180, "red"), perfPoint(t0 + 3600, "red")]
    expect("perf stretches: neighbours joined, the hole left out", PerfStats.stretches(day).map { "\($0.level ?? "-")\(Int($0.minutes))" }, ["green1", "yellow2", "red1", "red1"])
    expect("perf minutes: a hole does not count", [PerfStats.minutes(day, level: "yellow"), PerfStats.minutes(day, level: "red")], [2, 2])
    var closed = [perfPoint(t0), perfPoint(t0 + 60), perfPoint(t0 + 120), perfPoint(t0 + 180)]
    expect("perf gate: old lines do not say", PerfStats.longestClosed(closed) == nil, true)
    for i in closed.indices { closed[i].adm = i == 0 ? 1 : 0 }
    expect("perf gate: longest closed", PerfStats.longestClosed(closed) ?? -1, 3)

    // --- hours ---
    let minutes = (0..<60).map { (i: Int) -> PerfHistoryPoint in
        let level = i < 10 ? "yellow" : (i < 13 ? "red" : "green")
        return perfPoint(t0 + i * 60, level, load: Double(i), swap: i)
    }
    let hour = PerfHour.from(minutes)[0]
    expect("perf hour: minutes per level", [hour.minutes, hour.yellow, hour.red], [60, 10, 3])
    expect("perf hour: peaks", [hour.loadPeak ?? 0, Double(hour.swapPeak ?? 0)], [59.0, 59.0])
    expect("perf hour: the worst level as a point", hour.point.lvl ?? "", "red")
    let half = PerfHour(t: t0, minutes: 30, yellow: 1, red: 0)
    expect("perf hours: the fuller hour counts", PerfHour.merged([half], minutes).map(\.yellow), [10])
    expect("perf hours: the file keeps what the minutes no longer have", PerfHour.merged([hour], [minutes[0]]).map(\.minutes), [60])

    let file = PerfHour.parse(Data(#"{"t":\#(t0),"n":58,"y":4,"r":1,"lpc":0.7,"pk":{"l":2.5,"s":900},"free":33,"checks":2,"g":[["claude",4000]]}"#.utf8) + Data("\n{\"t\":5}\nbroken\n".utf8))
    expect("perf hours: the file's line, a foreign one left out", file.map { "\($0.minutes) \($0.yellow) \($0.red) \($0.loadPeak ?? 0) \($0.swapPeak ?? 0)" }, ["58 4 1 2.5 900"])
    expect("perf hours: the groups reach the chart", file[0].point.g?.first?.key ?? "", "claude")

    // --- the week ---
    let next = PerfHour(t: t0 + 7 * 86_400, minutes: 60, yellow: 0, red: 1)
    let heat = PerfStats.heat([hour, next], calendar: cal)
    let wd = cal.component(.weekday, from: Date(timeIntervalSince1970: Double(t0)))
    let cell = heat.first { $0.weekday == wd && $0.hour == 0 }!
    expect("perf heat: 168 cells, the first day first", [heat.count, heat[0].weekday], [168, 2])
    expect("perf heat: the mean of two weeks", [cell.yellow, cell.red, Double(cell.hours)], [5.0, 2.0, 2.0])
    expect("perf heat: not measured is not quiet", heat.first { $0.weekday == wd && $0.hour == 5 }?.hours ?? -1, 0)

    // --- the pale line ---
    let from = Date(timeIntervalSince1970: Double(t0 + 86_400)), to = from.addingTimeInterval(3600)
    expect("perf compare: yesterday moved onto today", PerfStats.compare([hour], .yesterday, from: from, to: to).map(\.t), [t0 + 86_400 + 1800])
    expect("perf compare: no data a week ago", PerfStats.compare([hour], .weekday, from: from, to: to).isEmpty, true)
    expect("perf compare: a week only with the week before", [PerfCompare.yesterday.fits(minutes: 10_080), PerfCompare.weekday.fits(minutes: 10_080), PerfCompare.weekday.fits(minutes: 43_200)], [false, true, false])

    // --- groups ---
    var g = [perfPoint(t0), perfPoint(t0 + 60), perfPoint(t0 + 120), perfPoint(t0 + 6000)]
    g[0].g = [PerfHistoryGroup(key: "checks", mb: 2048), PerfHistoryGroup(key: "claude", mb: 1024)]
    g[1].g = [PerfHistoryGroup(key: "claude", mb: 1024)]
    g[3].g = [PerfHistoryGroup(key: "new-group", mb: 1024)]
    let area = PerfStats.groups(g)
    expect("perf groups: fixed order", area.prefix(3).map(\.key), ["claude", "checks", "other"])
    expect("perf groups: an unknown group is Other, after a hole", area.last.map { "\($0.key) \($0.gb) \($0.run)" } ?? "", "other 1.0 1")

    // --- table and export ---
    var rows = [perfPoint(t0, "red", load: 3), perfPoint(t0 + 60, "yellow", load: nil), perfPoint(t0 + 120)]
    rows[0].top = [PerfHistoryProc(name: "vitest", mb: 3200, group: "checks")]
    rows[1].top = [PerfHistoryProc(name: "=sum,\"x\"", mb: 1, group: "other")]
    expect("perf filter: busy", PerfStats.filter(rows, level: .busy, text: "").count, 2)
    expect("perf filter: by process", PerfStats.filter(rows, level: .all, text: "VITE").map(\.t), [t0])
    let csv = PerfStats.csv(rows).split(separator: "\n").map(String.init)
    expect("perf csv: a header and a line each", csv.count, 4)
    expect("perf csv: a missing load is empty", csv[2].contains("Z,yellow,,,"), true)
    expect("perf csv: quoted, and no formula", csv[2].hasSuffix("\"'=sum,\"\"x\"\"=1\""), true)
    let json = (try? JSONSerialization.jsonObject(with: PerfStats.json(rows))) as? [[String: Any]] ?? []
    expect("perf json: a missing sensor is a missing key", [json.count == 3, json[1]["load_per_core"] == nil, json[0]["load_per_core"] != nil], [true, true, true])
}
