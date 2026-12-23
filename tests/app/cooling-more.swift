// Tests of app/CoolingMore.swift and the pieces of the line in app/CoolingChart.swift.

import Foundation

@MainActor func suite_cooling_more() {
    func s(_ minute: Int, _ c: Double?, _ lpc: Double? = 1.0, pad: Bool = false, st: Int = 0, fan: Double? = nil, room: Double? = nil, pos: String? = nil) -> CoolingSample {
        CoolingSample(t: minute * 60, c: c, fan: fan, st: st, lpc: lpc, pad: pad, room: room, pos: pos)
    }

    // Minutes and spread per side. The first ten minutes after the switch do not count.
    let flat = (0..<20).map { s($0, 80 + Double($0 % 5), room: 20) } + (20..<50).map { s($0, 70 + Double($0 % 5), pad: true, room: 20) }
    let mid = CoolingCompare.compare(flat)[1]
    expect("cooling more: minutes of both sides", [mid.without.n, mid.with.n], [20, 20])
    expect("cooling more: the middle half", mid.without.spread == 81...83, true)
    expect("cooling more: three values have no spread", CoolingMore.spread([1, 2, 3]) == nil, true)
    expect("cooling more: far apart is no chance", CoolingMore.withinSpread(mid), false)
    expect("cooling more: above the room", [mid.without.aboveRoom ?? -1, mid.with.aboveRoom ?? -1], [62.0, 52.0])
    expect("cooling more: the line names minutes and spread", CoolingMore.detail(mid).contains("81–83 °C"), true)
    let near = CoolingCompare.compare((0..<20).map { s($0, 80 + Double($0 % 5)) } + (20..<50).map { s($0, 80 + Double($0 % 5), pad: true) })[1]
    expect("cooling more: the same temperatures are within the spread", CoolingMore.withinSpread(near), true)
    expect("cooling more: no room typed in, nothing above it", near.with.aboveRoom == nil, true)

    // The position: another one settles like the pad, and only its minutes can be compared.
    let moved = (0..<20).map { s($0, 80, pos: "lid") } + (20..<50).map { s($0, 70) }
    expect("cooling more: a new position settles first", CoolingCompare.settled(moved).count, 40)
    expect("cooling more: only this position", CoolingCompare.compare(moved, position: "lid")[1].without.n, 20)
    expect("cooling more: no mark is a position too", CoolingCompare.compare(moved, position: "")[1].without.n, 20)
    expect("cooling more: marks in a fixed order", CoolingPosition.toggled("stand", .lid), "lid+stand")
    expect("cooling more: and off again", CoolingPosition.toggled("lid+stand", .lid), "stand")
    expect("cooling more: an unknown mark is ignored", CoolingPosition.text(CoolingPosition.marks("moon+display")), "display")

    // The room temperature.
    expect("cooling room: a comma works", CoolingRoom.parse(" 21,5 °C") ?? -1, 21.5)
    expect("cooling room: nonsense is nothing", ["", "warm", "80", "-3"].allSatisfy { CoolingRoom.parse($0) == nil }, true)
    let now = Date(timeIntervalSince1970: 1_800_000_000), at = 1_800_000_000.0
    expect("cooling room: counts for twelve hours", CoolingRoom.current(21, at: at - 11 * 3600, now: now) ?? -1, 21.0)
    expect("cooling room: then no longer", CoolingRoom.current(21, at: at - 12 * 3600, now: now) == nil, true)
    expect("cooling room: never typed in", CoolingRoom.current(0, at: 0, now: now) == nil, true)
    let marked = CoolingMore.marked(s(1, 50), room: 21, position: "")
    expect("cooling more: a minute without marks says so", marked.pos == nil && marked.room == 21, true)
    let old = CoolingLog.load(text: #"{"t":60,"c":50,"st":0,"pad":false}"# + "\n")
    expect("cooling more: lines from before still read", old.first == s(1, 50, nil), true)

    // The forgotten switch: an hour, then ten minutes that differ.
    let end = 70 * 60
    func hour(_ old: Double, _ new: Double, pad: Bool, fans: (Double, Double)? = nil, load: Double = 1.0) -> [CoolingSample] {
        (1...70).map { m in s(m, m <= 60 ? old : new, m <= 60 ? 1.0 : load, pad: pad, fan: fans.map { m <= 60 ? $0.0 : $0.1 }) }
    }
    func hint(_ x: [CoolingSample], switched: Int = 0, dismissed: Int = -100_000) -> CoolingMore.Hint? {
        CoolingMore.hint(x, switched: switched, dismissed: dismissed, now: end)
    }
    expect("cooling hint: cooler without the pad", hint(hour(80, 72, pad: false)) == .turnOn, true)
    expect("cooling hint: cooler with the pad is as it should be", hint(hour(80, 72, pad: true)) == nil, true)
    expect("cooling hint: warmer with the pad", hint(hour(70, 78, pad: true)) == .turnOff, true)
    expect("cooling hint: slower fans alone", hint(hour(80, 79, pad: false, fans: (4000, 3000))) == .turnOn, true)
    expect("cooling hint: faster fans explain a cooler Mac", hint(hour(80, 72, pad: false, fans: (3000, 4000))) == nil, true)
    expect("cooling hint: less load explains it too", hint(hour(80, 72, pad: false, load: 0.4)) == nil, true)
    expect("cooling hint: a small step is none", hint(hour(80, 76, pad: false)) == nil, true)
    expect("cooling hint: switched a moment ago", hint(hour(80, 72, pad: false), switched: end - 60) == nil, true)
    expect("cooling hint: answered with No", hint(hour(80, 72, pad: false), dismissed: end - 60) == nil, true)
    expect("cooling hint: no sensor, no hint", hint((1...70).map { s($0, nil) }) == nil, true)
    var lid = hour(80, 72, pad: false)
    lid[65].pos = "lid"
    expect("cooling hint: the position changed", hint(lid) == nil, true)

    // Hot minutes per day; a day without a line is not there.
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let days = CoolingMore.days([s(1, 90, st: 2), s(2, 95, st: 3), s(3, 60), s(4, 60)] + [s(2 * 1440 + 1, 50)], calendar: cal)
    expect("cooling days: only measured days", days.count, 2)
    expect("cooling days: serious, critical, measured", [days[0].serious, days[0].critical, days[0].measured], [1, 1, 4])
    expect("cooling days: the throttled share", days[0].share, 0.5)
    expect("cooling days: a cool day is a real 0", days[1].share, 0.0)
    expect("cooling days: an empty log has none", CoolingMore.days([], calendar: cal).isEmpty, true)

    // The dots and the line.
    expect("cooling scatter: both sensors or no dot", CoolingMore.scatter([s(1, 50), s(2, nil, fan: 2000), s(3, 50, fan: 2000)]).map(\.t), [180])
    expect("cooling scatter: thinned", CoolingMore.scatter((0..<1000).map { s($0, 50, fan: 2000) }, most: 100).count, 100)
    let line = CoolingPiece.pieces([s(1, 50), s(2, 50), s(30, 50), s(31, 50), s(32, 50, pad: true)])
    expect("cooling line: a hole and the switch end a piece", line.map(\.piece), [1, 1, 2, 2, 3])
}
