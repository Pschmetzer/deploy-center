// App tests: the main list by keyboard: ⇧⌥↓ / ⇧⌥↑ to the next / previous waiting row, and when ⌘L shows a build log.

import AppKit

@MainActor func suite_list_keys() {
    func row(_ id: String, waiting: Bool = false, failed: Bool = false) -> Item {
        var i = Item(id: id, name: id, detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        i.lastAt = Date(timeIntervalSince1970: 1_000); i.lastState = failed ? "ERROR" : "READY"
        i.changed = waiting
        return i
    }
    // A failed row that also has new commits counts as failed (as the row shows it), not as waiting.
    let rows = [row("a", waiting: true), row("b"), row("c", waiting: true, failed: true), row("d", waiting: true), row("e")]
    let k = rows.map { Store.key($0) }
    expect("keys: nothing highlighted, down goes to the first waiting", ListKeys.waitingTarget(from: nil, in: rows, forward: true) ?? "nil", k[0])
    expect("keys: nothing highlighted, up goes to the last waiting", ListKeys.waitingTarget(from: nil, in: rows, forward: false) ?? "nil", k[3])
    expect("keys: down skips a failed row with new commits", ListKeys.waitingTarget(from: k[0], in: rows, forward: true) ?? "nil", k[3])
    expect("keys: down from the last waiting wraps", ListKeys.waitingTarget(from: k[3], in: rows, forward: true) ?? "nil", k[0])
    expect("keys: up from a row without changes", ListKeys.waitingTarget(from: k[4], in: rows, forward: false) ?? "nil", k[3])
    expect("keys: none waits", ListKeys.waitingTarget(from: nil, in: [rows[1], rows[4]], forward: true), nil as String?)
    expect("keys: the failed jump still finds the failed row", FailedJump.target(from: nil, in: rows, forward: true) ?? "nil", k[2])
    // J / K: one row down / up, stopping at the ends; from nothing J takes the first and K the last.
    expect("keys: j steps down", ListKeys.step(from: k[1], in: rows, forward: true) ?? "nil", k[2])
    expect("keys: k steps up", ListKeys.step(from: k[1], in: rows, forward: false) ?? "nil", k[0])
    expect("keys: j stops at the end", ListKeys.step(from: k[4], in: rows, forward: true) ?? "nil", k[4])
    expect("keys: k stops at the start", ListKeys.step(from: k[0], in: rows, forward: false) ?? "nil", k[0])
    expect("keys: j from nothing takes the first", ListKeys.step(from: nil, in: rows, forward: true) ?? "nil", k[0])
    expect("keys: k from a vanished row takes the last", ListKeys.step(from: "x/gone", in: rows, forward: false) ?? "nil", k[4])
    expect("keys: no rows, no step", ListKeys.step(from: nil, in: [], forward: true), nil as String?)
    // ⌘L: only where the platform can show a log (unknown counts as yes, as the row's menu does).
    expect("keys: a log where the platform has logs", ListKeys.canShowLog(logs: true), true)
    expect("keys: no log where it has none", ListKeys.canShowLog(logs: false), false)
    expect("keys: an unknown platform still offers it", ListKeys.canShowLog(logs: nil), true)
}
