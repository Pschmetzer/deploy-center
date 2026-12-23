// Fixes from the roadmap's app list: paths in log signatures, the reminder's working days.
import Foundation

func suite_inbox_backlog() {
    expect("signature: and/or is no path", LogGroups.signature("Error: read and/or write"), "error: read and/or write")
    expect("signature: a relative file path goes", LogGroups.signature("Error at src/a/b.ts"), "error at <path>")
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let saturday = ISO8601DateFormatter().date(from: "2026-01-03T12:00:00Z")!
    let monday = ISO8601DateFormatter().date(from: "2026-01-05T12:00:00Z")!
    expect("reminder: weekends off when asked", Store.reminderDay(saturday, weekdaysOnly: true, calendar: cal), false)
    expect("reminder: Monday", Store.reminderDay(monday, weekdaysOnly: true, calendar: cal), true)
}
