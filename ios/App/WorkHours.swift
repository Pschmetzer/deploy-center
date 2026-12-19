// Deploy Center for iPhone — working hours (ideas 74 A57, A58, B116): when a company account is shown, and when the
// shift of a shared on-call iPhone ends. A span may run over midnight ("22:00"–"06:00") and leave out the weekend.
// Pure: ios/Tests checks it.

import Foundation

struct WorkHours: Codable, Equatable {
    var from = "08:00"
    var to = "18:00"
    /// 1 = Sunday … 7 = Saturday, as Calendar counts. Default Monday to Friday.
    var days: Set<Int> = [2, 3, 4, 5, 6]

    static func minutes(_ hm: String) -> Int? {
        let p = hm.split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    var valid: Bool { Self.minutes(from) != nil && Self.minutes(to) != nil && from != to && !days.isEmpty && days.isSubset(of: 1...7) }

    /// Whether <now> is inside. A span over midnight belongs to the day it starts on: Friday 22:00–06:00 covers
    /// Saturday 03:00, and Sunday 22:00 is outside when Sunday is not a work day. An invalid span is never inside.
    func contains(_ now: Date, calendar: Calendar = .current) -> Bool {
        guard valid, let f = Self.minutes(from), let t = Self.minutes(to) else { return false }
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard let wd = c.weekday else { return false }
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        if f < t { return days.contains(wd) && m >= f && m < t }
        if m >= f { return days.contains(wd) }
        let yesterday = wd == 1 ? 7 : wd - 1
        return m < t && days.contains(yesterday)
    }

    /// When the span that holds <now> ends (for the end of a shift), or nil when <now> is outside.
    func end(after now: Date, calendar: Calendar = .current) -> Date? {
        guard contains(now, calendar: calendar), let t = Self.minutes(to) else { return nil }
        var next = calendar.date(bySettingHour: t / 60, minute: t % 60, second: 0, of: now) ?? now
        if next <= now { next = calendar.date(byAdding: .day, value: 1, to: next) ?? next }
        return next
    }

    /// Shift on a shared iPhone: signed out at <end> at the latest; true once it is past.
    static func shiftOver(endsAt: Date?, now: Date) -> Bool { endsAt.map { now >= $0 } ?? false }

    func says() -> String {
        let names = Calendar(identifier: .gregorian).shortWeekdaySymbols
        let d = days.sorted().map { names[$0 - 1] }.joined(separator: ", ")
        return "\(d) \(from)–\(to)"
    }
}
