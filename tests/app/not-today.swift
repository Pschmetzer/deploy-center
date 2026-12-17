// App tests: "Not today" (Snooze.swift). Called from tests/app/main.swift.

import Foundation

@MainActor func suite_snooze() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000 + 3600)   // some evening hour
    let next = Snooze.untilTomorrow(now: now, calendar: cal)
    expect("not today runs to the next midnight", cal.startOfDay(for: next) == next && next > now && next.timeIntervalSince(now) <= 86_400, true)
    let m = ["a": next.timeIntervalSince1970, "b": now.timeIntervalSince1970 - 5]
    expect("only a mark whose time is over expires", Snooze.expired(m, now: now), ["b"])
    expect("after midnight both are back", Snooze.expired(m, now: next), ["a", "b"])
}
