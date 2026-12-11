// App tests: round 18 (app), idea 10: ⌥↓ / ⌥↑ to the next / previous failed row. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round18_jump() {
    func row(_ id: String, failed: Bool) -> Item {
        var i = Item(id: id, name: id, detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        i.lastAt = Date(timeIntervalSince1970: 1_000); i.lastState = failed ? "ERROR" : "READY"
        return i
    }
    let rows = [row("a", failed: false), row("b", failed: true), row("c", failed: false), row("d", failed: true)]
    let k = rows.map { Store.key($0) }
    expect("18-10 nothing highlighted: down goes to the first failed", FailedJump.target(from: nil, in: rows, forward: true) ?? "nil", k[1])
    expect("18-10 nothing highlighted: up goes to the last failed", FailedJump.target(from: nil, in: rows, forward: false) ?? "nil", k[3])
    expect("18-10 down from a failed row: the next one", FailedJump.target(from: k[1], in: rows, forward: true) ?? "nil", k[3])
    expect("18-10 down from the last failed: wraps", FailedJump.target(from: k[3], in: rows, forward: true) ?? "nil", k[1])
    expect("18-10 up from a green row", FailedJump.target(from: k[2], in: rows, forward: false) ?? "nil", k[1])
    expect("18-10 up from the first failed: wraps", FailedJump.target(from: k[1], in: rows, forward: false) ?? "nil", k[3])
    expect("18-10 highlight filtered away: from the top", FailedJump.target(from: "vercel/gone", in: rows, forward: true) ?? "nil", k[1])
    expect("18-10 none failed", FailedJump.target(from: k[0], in: [rows[0], rows[2]], forward: true), nil as String?)
}
