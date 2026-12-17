// App tests: the cooling-pad comparison (Cooling.swift). Called from tests/app/main.swift.

import AppKit

@MainActor func suite_cooling() {
    func s(_ t: Int, _ c: Double, _ lpc: Double, _ pad: Bool, st: Int = 0, fan: Double? = nil) -> CoolingSample {
        CoolingSample(t: t, c: c, fan: fan, st: st, lpc: lpc, pad: pad)
    }
    expect("cooling: median odd", CoolingCompare.median([3, 1, 2]) ?? -1, 2.0)
    expect("cooling: median even", CoolingCompare.median([4, 1, 2, 3]) ?? -1, 2.5)
    // 20 minutes without, then 30 with: the first 10 after the switch drop out.
    var all = (0..<20).map { s($0 * 60, 80, 1.0, false, st: 1, fan: 5000) }
    all += (20..<50).map { s($0 * 60, 70, 1.0, true, fan: 3000) }
    let ok = CoolingCompare.settled(all)
    expect("cooling: settle drops 10 min after switch", ok.filter(\.pad).count, 20)
    let mid = CoolingCompare.compare(all)[1]
    expect("cooling: medium band has enough", mid.enough, true)
    expect("cooling: medians", "\(mid.without.celsius ?? 0)/\(mid.with.celsius ?? 0)", "80.0/70.0")
    expect("cooling: warm share", "\(mid.without.warmShare)/\(mid.with.warmShare)", "1.0/0.0")
    expect("cooling: idle band not enough", CoolingCompare.compare(all)[0].enough, false)
    expect("cooling: summary shows delta", CoolingCompare.summary(mid).contains("-10.0"), true)
    expect("cooling: no load sample ignored", CoolingCompare.settled([CoolingSample(t: 0, c: 1, fan: nil, st: 0, lpc: nil, pad: false)]).count, 0)
    let line = try! JSONEncoder().encode(s(1, 2, 3, true))
    expect("cooling: round trip", CoolingLog.load(text: String(decoding: line, as: UTF8.self) + "\n"), [s(1, 2, 3, true)])
}
