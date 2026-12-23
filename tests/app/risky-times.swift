// "Friday 16:40 – really?" (RiskyTimes.swift): a soft hint in the deploy question from times the person marked.
import Foundation

func suite_risky_times() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    let utc = TimeZone(identifier: "UTC")!
    // 2030-01-04 is a Friday, 2030-01-05 a Saturday.
    let fri = at(2030, 1, 4, 16, 40), sat = at(2030, 1, 5, 1, 0), monday = at(2030, 1, 7, 10, 0)
    expect("risky: nothing marked, nothing said", RiskyTimes.hint("", at: fri, local: utc) == nil, true)
    expect("risky: Friday afternoon is marked", RiskyTimes.isRisky("fri 15:00-24:00", at: fri, local: utc), true)
    expect("risky: Friday morning is not", RiskyTimes.isRisky("fri 15:00-24:00", at: at(2030, 1, 4, 9, 0), local: utc), false)
    expect("risky: Monday is not", RiskyTimes.isRisky("fri 15:00-24:00", at: monday, local: utc), false)
    expect("risky: a block over midnight reaches the next morning", RiskyTimes.isRisky("fri 22:00-06:00", at: sat, local: utc), true)
    expect("risky: a day without times is the whole day", RiskyTimes.isRisky("sat", at: sat, local: utc), true)
    expect("risky: full day names read", RiskyTimes.isRisky("Friday 15:00-24:00", at: fri, local: utc), true)
    expect("risky: several lines, one matches", RiskyTimes.isRisky("mon 08:00-09:00\nfri 15:00-24:00", at: fri, local: utc), true)
    expect("risky: a bad line is named", RiskyTimes.problem("fri 15:00-24:00\nsoon 9-10"), "soon 9-10")
    expect("risky: good lines have no problem", RiskyTimes.problem("fri 15:00-24:00\n\ndaily 22:00-23:00") == nil, true)
    expect("risky: the hint names the moment", RiskyTimes.hint("fri 15:00-24:00", at: fri, local: utc)?.contains("16:40") ?? false, true)
}
