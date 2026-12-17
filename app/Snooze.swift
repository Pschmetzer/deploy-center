// Deploy Center — "Not today" (IDEEN-NACHTRAG 55): a project leaves the list until the next morning,
// then comes back by itself. It rides on the "hidden" marks (so "N hidden" and "Show all" work as before);
// this file only knows when a mark runs out. Nothing here deploys.

import Foundation

enum Snooze {
    /// 00:00 of the next day, in the Mac's calendar.
    static func untilTomorrow(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
    }
    /// The keys whose time is over (the list shows them again).
    static func expired(_ until: [String: Double], now: Date = Date()) -> [String] {
        until.filter { $0.value <= now.timeIntervalSince1970 }.map(\.key).sorted()
    }
}
