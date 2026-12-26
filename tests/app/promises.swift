// `deploys promise` in the app (Promises.swift): the file, the words for a due day, the reminder the day before.
import Foundation

func suite_promises() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let now = ISO8601DateFormatter().date(from: "2026-06-15T12:00:00Z")!   // a Monday
    let list = Promises.parse(Data(#"[{"id":2,"project":"shop","due":"2026-06-19","text":"Export"},{"id":1,"project":"shop","due":"2026-06-16","text":"Login"},{"id":3,"project":"api","due":"2026-07-01","text":"Rates"}]"#.utf8))
    expect("promises: the soonest of a project", Promises.next("shop", in: list)?.id, 1)
    expect("promises: a broken file is none", Promises.parse(Data("{}".utf8)).count, 0)
    let words = { (due: String) in PromiseDue.words(due, now: now, german: true, calendar: cal) }
    expect("promises: a weekday within a week", words("2026-06-19"), "fällig Freitag")
    expect("promises: tomorrow", words("2026-06-16"), "morgen fällig")
    expect("promises: overdue", words("2026-06-12"), "3 Tage überfällig")
    expect("promises: no such day", words("2026-02-30") == nil, true)
    expect("promises: told the day before, once", Promises.toRemind(list, told: [], now: now, calendar: cal).map(\.id), [1])
    expect("promises: not again", Promises.toRemind(list, told: ["1|2026-06-16"], now: now, calendar: cal).count, 0)
    expect("promises: not at night", Promises.toRemind(list, told: [], now: now.addingTimeInterval(-10 * 3600), calendar: cal).count, 0)
}
