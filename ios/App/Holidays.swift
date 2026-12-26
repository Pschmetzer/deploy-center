// Deploy Center for iPhone — public holidays, computed on the phone (no file from the net): Germany with each Land,
// Austria, Switzerland (the days most cantons keep), the United States (federal days on their own date). For a freeze or
// the days a deploy plan skips. The same rules as `deploys holidays` (lib/x-holidays.sh); both are tested against
// ios/Tests/fixtures/holidays/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum Holidays {
    enum Country: String, CaseIterable { case DE, AT, CH, US }
    static let regions = ["BW", "BY", "BE", "BB", "HB", "HH", "HE", "MV", "NI", "NW", "RP", "SL", "SN", "ST", "SH", "TH"]

    struct Day: Equatable {
        var date: String   // YYYY-MM-DD
        var id: String
        var name: String { Holidays.name(id) }
    }

    private static var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return c
    }()

    static func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) ?? Date(timeIntervalSince1970: 0)
    }
    static func iso(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    private static func plus(_ d: Date, _ n: Int) -> Date { d.addingTimeInterval(Double(n) * 86400) }
    /// 1 Sunday … 7 Saturday (Calendar's numbering).
    private static func weekday(_ d: Date) -> Int { cal.component(.weekday, from: d) }

    /// Easter Sunday (anonymous Gregorian algorithm).
    static func easter(_ y: Int) -> Date {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        return date(y, (h + l - 7 * m + 114) / 31, (h + l - 7 * m + 114) % 31 + 1)
    }
    /// The n-th weekday (1 Sunday … 7 Saturday) of a month.
    static func nth(_ y: Int, _ mo: Int, _ wd: Int, _ n: Int) -> Date {
        let first = date(y, mo, 1)
        return plus(first, ((wd - weekday(first)) % 7 + 7) % 7 + 7 * (n - 1))
    }
    static func last(_ y: Int, _ mo: Int, _ wd: Int) -> Date {
        let l = mo == 12 ? date(y, 12, 31) : plus(date(y, mo + 1, 1), -1)
        return plus(l, -(((weekday(l) - wd) % 7 + 7) % 7))
    }

    static func days(_ y: Int, _ country: Country, region: String? = nil) -> [Day] {
        let e = easter(y), r = region ?? ""
        var out: [(String, Date)] = []
        func on(_ list: [String]) -> Bool { list.contains(r) }
        switch country {
        case .DE:
            out = [("new-year", date(y, 1, 1)), ("good-friday", plus(e, -2)), ("easter-monday", plus(e, 1)), ("labour-day", date(y, 5, 1)),
                   ("ascension", plus(e, 39)), ("whit-monday", plus(e, 50)), ("german-unity", date(y, 10, 3)),
                   ("christmas", date(y, 12, 25)), ("st-stephen", date(y, 12, 26))]
            if on(["BW", "BY", "ST"]) { out.append(("epiphany", date(y, 1, 6))) }
            if on(["BW", "BY", "HE", "NW", "RP", "SL"]) { out.append(("corpus-christi", plus(e, 60))) }
            if on(["BY", "SL"]) { out.append(("assumption", date(y, 8, 15))) }
            if on(["BW", "BY", "NW", "RP", "SL"]) { out.append(("all-saints", date(y, 11, 1))) }
            if on(["BB", "HB", "HH", "MV", "NI", "SN", "ST", "SH", "TH"]) { out.append(("reformation", date(y, 10, 31))) }
            if r == "BB" { out += [("easter-sunday", e), ("whit-sunday", plus(e, 49))] }
            if on(["BE", "MV"]) { out.append(("womens-day", date(y, 3, 8))) }
            if r == "TH" { out.append(("childrens-day", date(y, 9, 20))) }
            if r == "SN" { let d = date(y, 11, 22); out.append(("repentance", plus(d, -(((weekday(d) - 4) % 7 + 7) % 7)))) }
        case .AT:
            out = [("new-year", date(y, 1, 1)), ("epiphany", date(y, 1, 6)), ("easter-monday", plus(e, 1)), ("labour-day", date(y, 5, 1)),
                   ("ascension", plus(e, 39)), ("whit-monday", plus(e, 50)), ("corpus-christi", plus(e, 60)), ("assumption", date(y, 8, 15)),
                   ("national-day-at", date(y, 10, 26)), ("all-saints", date(y, 11, 1)), ("immaculate-conception", date(y, 12, 8)),
                   ("christmas", date(y, 12, 25)), ("st-stephen", date(y, 12, 26))]
        case .CH:
            out = [("new-year", date(y, 1, 1)), ("good-friday", plus(e, -2)), ("easter-monday", plus(e, 1)), ("ascension", plus(e, 39)),
                   ("whit-monday", plus(e, 50)), ("national-day-ch", date(y, 8, 1)), ("christmas", date(y, 12, 25)), ("st-stephen", date(y, 12, 26))]
        case .US:
            out = [("new-year", date(y, 1, 1)), ("mlk-day", nth(y, 1, 2, 3)), ("presidents-day", nth(y, 2, 2, 3)), ("memorial-day", last(y, 5, 2)),
                   ("juneteenth", date(y, 6, 19)), ("independence-day", date(y, 7, 4)), ("labor-day-us", nth(y, 9, 2, 1)),
                   ("columbus-day", nth(y, 10, 2, 2)), ("veterans-day", date(y, 11, 11)), ("thanksgiving", nth(y, 11, 5, 4)),
                   ("christmas", date(y, 12, 25))]
        }
        return out.map { Day(date: iso($0.1), id: $0.0) }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// Is this day (YYYY-MM-DD) a holiday there? The name, or nil.
    static func holiday(on day: String, _ country: Country, region: String? = nil) -> Day? {
        guard let y = Int(day.prefix(4)) else { return nil }
        return days(y, country, region: region).first { $0.date == day }
    }

    /// freeze {"holidays": "DE-BY"} of a team file: every holiday of the year before <now> to the year after, as
    /// `deploys` expands it (lib/teamholidays.sh); nil: not DE, DE-<Land>, AT, CH or US.
    static func freezeDays(_ spec: String, now: Date, yearsBack: Int = 1) -> [Day]? {
        let p = spec.uppercased().split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let country = Country(rawValue: p[0]), p.count == 1 || (p.count == 2 && country == .DE && regions.contains(p[1])),
              let y = Int(iso(now).prefix(4)) else { return nil }
        return (y - yearsBack ... y + 1).flatMap { days($0, country, region: p.count == 2 ? p[1] : nil) }
    }

    static func name(_ id: String) -> String {
        switch id {
        case "new-year": return L("New Year's Day", "Neujahr")
        case "epiphany": return L("Epiphany", "Heilige Drei Könige")
        case "womens-day": return L("International Women's Day", "Internationaler Frauentag")
        case "good-friday": return L("Good Friday", "Karfreitag")
        case "easter-sunday": return L("Easter Sunday", "Ostersonntag")
        case "easter-monday": return L("Easter Monday", "Ostermontag")
        case "labour-day": return L("Labour Day", "Tag der Arbeit")
        case "ascension": return L("Ascension Day", "Christi Himmelfahrt")
        case "whit-sunday": return L("Whit Sunday", "Pfingstsonntag")
        case "whit-monday": return L("Whit Monday", "Pfingstmontag")
        case "corpus-christi": return L("Corpus Christi", "Fronleichnam")
        case "assumption": return L("Assumption Day", "Mariä Himmelfahrt")
        case "childrens-day": return L("World Children's Day", "Weltkindertag")
        case "german-unity": return L("Day of German Unity", "Tag der Deutschen Einheit")
        case "reformation": return L("Reformation Day", "Reformationstag")
        case "all-saints": return L("All Saints' Day", "Allerheiligen")
        case "repentance": return L("Day of Repentance and Prayer", "Buß- und Bettag")
        case "christmas": return L("Christmas Day", "1. Weihnachtstag")
        case "st-stephen": return L("St Stephen's Day", "2. Weihnachtstag")
        case "national-day-at": return L("Austrian National Day", "Nationalfeiertag")
        case "immaculate-conception": return L("Immaculate Conception", "Mariä Empfängnis")
        case "national-day-ch": return L("Swiss National Day", "Bundesfeier")
        case "independence-day": return L("Independence Day", "Unabhängigkeitstag")
        case "mlk-day": return "Martin Luther King Jr. Day"
        case "presidents-day": return "Presidents' Day"
        case "memorial-day": return "Memorial Day"
        case "juneteenth": return "Juneteenth"
        case "labor-day-us": return "Labor Day"
        case "columbus-day": return "Columbus Day"
        case "veterans-day": return "Veterans Day"
        case "thanksgiving": return "Thanksgiving"
        default: return id
        }
    }
}
