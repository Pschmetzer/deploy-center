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
    let clock24 = Locale(identifier: "de_DE")
    expect("risky: the hint names the moment", RiskyTimes.hint("fri 15:00-24:00", at: fri, local: utc, locale: clock24)?.contains("16:40") ?? false, true)

    // The alerts (menu bar, repeat the last run) say it too, for what goes live only.
    let live = [item(.vercel)]
    expect("risky: the alert names the marked time", DeployConfirm.warnings(live, riskyTimes: "fri 15:00-24:00", at: fri, local: utc).hasSuffix(RiskyTimes.hint("fri 15:00-24:00", at: fri, local: utc) ?? "-"), true)
    expect("risky: the alert outside it says nothing", DeployConfirm.warnings(live, riskyTimes: "fri 15:00-24:00", at: monday, local: utc), DeployConfirm.riskNote(live))
    expect("risky: previews alone are not warned about", DeployConfirm.warnings([], riskyTimes: "fri 15:00-24:00", at: fri, local: utc), "")

    // The app's language with the Mac's clock, whatever the clock of the Mac that runs this.
    var us24 = Locale.Components(identifier: "de_DE"); us24.hourCycle = .zeroToTwentyThree
    var de12 = Locale.Components(identifier: "de_DE"); de12.hourCycle = .oneToTwelve
    func shown(_ german: Bool, _ mac: Locale) -> String {
        var s = Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale(german: german, system: mac)); s.timeZone = utc
        return fri.formatted(s)
    }
    expect("clock: English on a 24 hour Mac", shown(false, Locale(components: us24)), "16:40")
    expect("clock: German keeps its own form", shown(true, Locale(components: us24)), "16:40")
    expect("clock: English on a 12 hour Mac", shown(false, Locale(identifier: "en_US")).hasSuffix("PM"), true)
    expect("clock: German on a 12 hour Mac", shown(true, Locale(components: de12)).hasSuffix("PM"), true)
    let week = ClaudeLimitText.when(fri.timeIntervalSince1970, locale: Locale(identifier: "en_US"))
    // AM or PM: the time is shown in the zone of the Mac that runs this.
    expect("clock: the Claude reset follows the clock", week.hasSuffix("AM") || week.hasSuffix("PM"), true)
}
