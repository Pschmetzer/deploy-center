// Deploy Center — "Not today" (IDEEN-NACHTRAG 55): a project leaves the list until the next morning (06:00, at least eight hours),
// then comes back by itself. It rides on the "hidden" marks (so "N hidden" and "Show all" work as before);
// this file only knows when a mark runs out. Nothing here deploys.

import Foundation

enum Snooze {
    /// The next 06:00 in the Mac's calendar that is at least eight hours away: hiding a project at 23:50 must
    /// not bring it back at 00:00.
    static func untilTomorrow(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let minimum = now.addingTimeInterval(8 * 3600)
        let fallback = now.addingTimeInterval(86_400)
        guard let next = calendar.nextDate(after: minimum.addingTimeInterval(-1), matching: DateComponents(hour: 6, minute: 0),
                                           matchingPolicy: .nextTime) else { return fallback }
        return next
    }
    /// The keys whose time is over (the list shows them again).
    static func expired(_ until: [String: Double], now: Date = Date()) -> [String] {
        until.filter { $0.value <= now.timeIntervalSince1970 }.map(\.key).sorted()
    }
}
