// App tests: the marks and the pad question (CoolingMarks.swift), minutes slowed down by heat (CoolingHeat.swift), spread
// and stretches (Cooling.swift, CoolingChart.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_cooling_marks() {
    func s(_ t: Int, _ c: Double?, fan: Double? = nil, lpc: Double? = 1, pad: Bool = false, st: Int = 0, room: Double? = nil, place: String? = nil) -> CoolingSample {
        CoolingSample(t: t, c: c, fan: fan, st: st, lpc: lpc, pad: pad, room: room, place: place)
    }

    // Room temperature by hand.
    expect("cooling room: comma", CoolingMarks.parseRoom(" 21,5 °C") ?? -1, 21.5)
    expect("cooling room: point", CoolingMarks.parseRoom("19.04") ?? -1, 19.0)
    expect("cooling room: no room", CoolingMarks.parseRoom("212") == nil && CoolingMarks.parseRoom("warm") == nil && CoolingMarks.parseRoom("") == nil, true)
    let name = testSuite("dc-tests-cooling-marks")
    guard let d = UserDefaults(suiteName: name) else { expect("cooling marks: defaults", false, true); return }
    d.removePersistentDomain(forName: name)
    expect("cooling marks: nothing set is nil, not 0", CoolingMarks.marked(s(1_000_000, 60), d), s(1_000_000, 60))
    d.set(21.5, forKey: CoolingMarks.roomKey); d.set(1_000_000, forKey: CoolingMarks.roomAtKey)
    d.set("stand", forKey: CoolingMarks.placeKey)
    expect("cooling marks: room and place", CoolingMarks.marked(s(1_000_060, 60), d), s(1_000_060, 60, room: 21.5, place: "stand"))
    expect("cooling marks: room is old after 12 hours", CoolingMarks.room(d, now: 1_000_000 + 12 * 3600) == nil, true)
    d.set("roof", forKey: CoolingMarks.placeKey)
    expect("cooling marks: unknown place", CoolingMarks.marked(s(1_000_060, 60), d).place == nil, true)
    d.removePersistentDomain(forName: name)
    expect("cooling marks: old lines still read", CoolingLog.load(text: #"{"t":60,"c":50,"st":0,"pad":false}"# + "\n"), [s(60, 50, lpc: nil)])
    expect("cooling: time stamp anywhere in the line", CoolingLog.lineTime(Substring(#"{"st":0,"t":1000300,"pad":true}"#)), 1_000_300)

    // Minutes, spread, room, place.
    expect("cooling: quartile", CoolingCompare.quantile([4, 1, 3, 2, 5], 0.25) ?? -1, 2.0)
    expect("cooling: quartile between two values", CoolingCompare.quantile([1, 2], 0.75) ?? -1, 1.75)
    expect("cooling: quartile of nothing", CoolingCompare.quantile([], 0.5) == nil, true)
    var all = (0..<41).map { s($0 * 60, 60 + Double($0 % 5) * 5, room: 20, place: "desk") }
    all += (41..<91).map { s($0 * 60, 60, pad: true, room: 22, place: "desk") }
    all += (91..<101).map { s($0 * 60, nil, pad: true, place: "desk") }
    let mid = CoolingCompare.compare(all)[1]
    expect("cooling: a missing sensor is no minute", mid.with.n, 40)
    expect("cooling: spread", "\(mid.without.low ?? 0)/\(mid.without.high ?? 0)", "65.0/75.0")
    expect("cooling: above the room", "\(mid.without.aboveRoom ?? 0)/\(mid.with.aboveRoom ?? 0)", "50.0/38.0")
    expect("cooling: detail names minutes and range", CoolingCompare.detail(mid).contains("40 min, 60–60 °C") && CoolingCompare.detail(mid).contains("41 min, 65–75 °C"), true)
    expect("cooling: only one place", CoolingCompare.compare(all, place: "stand")[1].with.n, 0)
    let empty = CoolingCompare.compare([])[1]
    expect("cooling: nothing measured has no spread", empty.with.low == nil && !CoolingCompare.detail(empty).contains("°C"), true)
    let moved = (0..<30).map { s($0 * 60, 60, place: $0 < 5 ? nil : ($0 < 10 ? "desk" : "stand")) }
    expect("cooling: another place needs time to settle, a first mark does not", CoolingCompare.settled(moved).count, 20)

    // The pad question: an hour at 80 °C, then 15 minutes at another temperature.
    let now = 100_000
    func run(_ c: Double?, fan: Double? = nil, before: Double? = nil, lpc: Double = 1, place: String? = nil, pad: Bool = false) -> [CoolingSample] {
        (0..<75).reversed().map { m in
            m >= 15 ? s(now - m * 60, 80, fan: before, pad: pad) : s(now - m * 60, c, fan: fan, lpc: lpc, pad: pad, place: place)
        }
    }
    func hint(_ x: [CoolingSample], on: Bool = false, quiet: Int = 0) -> CoolingPadHint? { CoolingPadHint.find(x, padOn: on, quietSince: quiet, now: now) }
    expect("pad question: cooler, switch off", hint(run(70)), CoolingPadHint(looksOn: true, celsius: -10, fan: nil))
    expect("pad question: cooler, switch on", hint(run(70, pad: true), on: true) == nil, true)
    expect("pad question: warmer, switch on", hint(run(90, pad: true), on: true), CoolingPadHint(looksOn: false, celsius: 10, fan: nil))
    expect("pad question: small change", hint(run(75)) == nil, true)
    expect("pad question: fans slower at the same temperature", hint(run(80, fan: 3000, before: 4500)), CoolingPadHint(looksOn: true, celsius: 0, fan: -1500))
    expect("pad question: fans slower but warmer", hint(run(86, fan: 3000, before: 4500)) == nil, true)
    expect("pad question: less load explains it", hint(run(70, lpc: 0.3)) == nil, true)
    expect("pad question: another place explains it", hint(run(70, place: "stand")) == nil, true)
    expect("pad question: no sensor", hint(run(nil)) == nil, true)
    expect("pad question: just switched or answered", hint(run(70), quiet: now - 3600) == nil, true)

    // Minutes slowed down by heat.
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
    let noon = 20_000 * 86_400 + 43_200     // noon on a day in 2024
    var log = (0..<10).map { s(noon - 600 + $0 * 60, 90, st: $0 < 4 ? 2 : ($0 < 5 ? 3 : 1)) }
    log += [s(noon - 2 * 86_400, 95, st: 3)]
    let days = CoolingHeat.perDay(log, now: Date(timeIntervalSince1970: TimeInterval(noon)), calendar: cal)
    expect("heat: seven days, today last", days.count, 7)
    expect("heat: today", "\(days[6].measured)/\(days[6].serious)/\(days[6].critical)", "10.0/4.0/1.0")
    expect("heat: share", days[6].share ?? -1, 0.5)
    expect("heat: a single reading is one minute, not the hole after it", "\(days[4].measured)/\(days[4].critical)", "1.0/1.0")
    expect("heat: a day without a reading has no share", days[5].share == nil, true)
    expect("heat: today in words", CoolingHeat.todayText(days[6]).contains("5") && CoolingHeat.todayText(days[6]).contains("10"), true)
    expect("heat: nothing measured is not 0 minutes", CoolingHeat.todayText(days[5]).contains("0"), false)
    expect("heat: one measured day has no week line", CoolingHeat.weekText([days[6]]) == nil, true)

    // Charts: gaps stay gaps.
    let line = [s(0, 50), s(60, 51), s(120, nil), s(180, 52), s(1_000, 53), s(1_060, 54, pad: true)]
    expect("chart: stretches end at a hole and at the switch", CoolingExport.stretches(line).map(\.points.count), [3, 1, 1])
    expect("chart: no points, no stretches", CoolingExport.stretches([]).count, 0)
    let dots = [s(0, 50, fan: 0), s(60, nil, fan: 2000), s(120, 60), s(180, 70, fan: 3000)]
    expect("scatter: needs both sensors, 0 RPM counts", CoolingExport.scatter(dots).map(\.t), [0, 180])
    expect("scatter: thinned", CoolingExport.scatter((0..<1000).map { s($0 * 60, 50, fan: 1) }).count <= 400, true)
}
