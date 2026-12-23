// App tests: the spoken answer to "How busy is my Mac?" (MacBusy.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_mac_busy() {
    let t0 = 1_800_000_000, now = Date(timeIntervalSince1970: Double(t0))
    let quiet = perfStatus("green", time: t0)
    let calm = MacBusyText.spoken(.green, quiet, now: now, demo: false)
    expect("mac busy: a quiet Mac is two sentences", calm, MacBusyText.level(.green) + " " + L("Load \(decimal(1)) per core.", "Last \(decimal(1)) pro Kern."))
    let busy = perfStatus("red", time: t0, extra: #","swap":{"usedMB":5120},"checks":{"running":2,"cap":2,"runs":[{"name":"vitest","weight":3}]}"#)
    let rising = (0..<25).map { perfPoint(t0 - 1440 + $0 * 60, load: $0 < 20 ? 0.5 : 2) }
    let loud = MacBusyText.spoken(.red, busy, recent: rising, waiting: 4, throttled: true, now: now, demo: false)
    expect("mac busy: overloaded first", loud.hasPrefix(MacBusyText.level(.red)), true)
    expect("mac busy: where the load is heading", loud.contains(PerfTrend.up.text), true)
    expect("mac busy: what weighs most", loud.contains("vitest"), true)
    expect("mac busy: swap", loud.contains(PerfText.gb(5120)), true)
    expect("mac busy: checks that run and wait", loud.contains("2 " + L("heavy checks run", "schwere Checks laufen") + ", 4 " + L("heavy checks wait", "schwere Checks warten")), true)
    expect("mac busy: the heat", loud.contains(L("runs hot", "heiß")), true)
    expect("mac busy: one check, one word", MacBusyText.spoken(.yellow, quiet, waiting: 1, now: now, demo: false).contains("1 " + L("heavy check waits", "schwerer Check wartet")), true)
    expect("mac busy: a little swap is not worth a sentence",
           MacBusyText.spoken(.green, perfStatus("green", time: t0, extra: #","swap":{"usedMB":300}"#), now: now, demo: false).contains("Swap"), false)
    expect("mac busy: demo mode names no project",
           MacBusyText.spoken(.red, perfStatus("red", time: t0, extra: #","checks":{"running":1,"cap":2,"runs":[{"name":"acme-api","weight":3}]}"#), now: now, demo: true).contains("acme-api"), false)
    expect("mac busy: no reading says why", MacBusyText.unknown(.missing).contains(PerfHealth.missing.reason ?? "?"), true)
}
