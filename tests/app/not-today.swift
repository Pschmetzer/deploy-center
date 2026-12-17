// App tests: "Not today" (Snooze.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_snooze() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000 + 3600)   // some evening hour
    let next = Snooze.untilTomorrow(now: now, calendar: cal)
    expect("not today runs to 06:00 at least eight hours away", cal.component(.hour, from: next) == 6 && cal.component(.minute, from: next) == 0
           && next.timeIntervalSince(now) >= 8 * 3600 && next.timeIntervalSince(now) <= 32 * 3600, true)
    let late = Date(timeIntervalSince1970: cal.startOfDay(for: now).timeIntervalSince1970 + 23 * 3600 + 50 * 60)
    expect("hidden at 23:50 it does not come back at midnight", Snooze.untilTomorrow(now: late, calendar: cal).timeIntervalSince(late) >= 8 * 3600, true)
    let m = ["a": next.timeIntervalSince1970, "b": now.timeIntervalSince1970 - 5]
    expect("only a mark whose time is over expires", Snooze.expired(m, now: now), ["b"])
    expect("after midnight both are back", Snooze.expired(m, now: next), ["a", "b"])
}
