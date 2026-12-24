// The balance under "Everything is live" (LiveBalance.swift).
import Foundation

func suite_live_balance() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func entry(_ ago: TimeInterval, _ result: String) -> JournalEntry {
        JournalEntry(at: now.addingTimeInterval(-ago), platform: "Vercel", name: "shop", result: result, seconds: nil, detail: nil)
    }
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let line = LiveBalance.line([entry(60, "live"), entry(3 * 86400, "live"), entry(30, "failed")], now: now, calendar: cal) { _ in "a minute ago" }
    expect("live balance: last and today", line ?? "", L("Last deploy a minute ago · 1 today", "Letzter Deploy a minute ago · heute 1"))
    expect("live balance: no deploy yet, no line", LiveBalance.line([entry(30, "failed")], now: now, calendar: cal) { _ in "" } == nil, true)
}
