// "How busy is my Mac?" (app/MacBusy.swift): the spoken answer, and what it leaves out when nothing was measured.
import Foundation

func suite_mac_busy() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func status(_ level: String, _ rest: String = "") -> PerfStatus {
        try! JSONDecoder().decode(PerfStatus.self, from: Data("{\"time\":1799999970,\"level\":\"\(level)\"\(rest)}".utf8))
    }
    func say(_ s: PerfStatus?, _ c: Double? = nil, _ w: Int? = 0, at: Date? = nil) -> String {
        MacBusyText.spoken(s, celsius: c, waiting: w, now: at ?? now, demo: false)
    }
    expect("mac busy: a quiet Mac without figures", say(status("green")), L("Your Mac has room to spare.", "Dein Mac hat genug Luft."))
    let red = status("red", #","admit":false,"load":{"one":40,"cores":8,"perCore":5},"swap":{"usedMB":6144},"checks":{"running":2,"cap":2,"runs":[{"name":"vitest","weight":2}]}"#)
    let text = say(red, 88.4, 4)
    expect("mac busy: overloaded, and by what", text.hasPrefix(L("Your Mac is overloaded, mostly vitest.", "Dein Mac ist überlastet, vor allem vitest.")), true)
    expect("mac busy: the waiting checks", text.contains(L("4 checks are waiting.", "4 Checks warten.")), true)
    expect("mac busy: the running checks", text.contains(L("2 heavy checks are running.", "2 schwere Checks laufen.")), true)
    expect("mac busy: swap and temperature", text.contains(L("gigabytes of swap, 88 degrees.", "Gigabyte Swap, 88 Grad.")), true)
    expect("mac busy: the gate", text.hasSuffix(PerfText.admit(red) + "."), true)
    expect("mac busy: one check is singular", say(red, nil, 1).contains(L("1 check is waiting.", "1 Check wartet.")), true)
    // Not measured is not said, and never as 0.
    let bare = say(status("yellow"), nil, nil)
    expect("mac busy: no zero figures", bare.contains("0"), false)
    // No level: say so instead of guessing.
    expect("mac busy: no reading", say(nil).contains(L("no reading", "noch keine Messung")), true)
    expect("mac busy: an unknown level", say(status("odd")).contains(L("I do not know", "Das weiß ich nicht")), true)
    expect("mac busy: an old reading is called old", say(red, 88, 4, at: now.addingTimeInterval(1200)).contains("20 min"), true)
}
