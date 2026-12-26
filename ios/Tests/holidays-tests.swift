// Checks of ios/App/Holidays.swift against ios/Tests/fixtures/holidays/cases.json, the table `deploys holidays`
// (tests/x/holidays.sh) is checked with too. Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runHolidayTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("holidays/cases.json")
    guard let data = try? Data(contentsOf: url),
          let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !cases.isEmpty else {
        check(false, "holidays: the fixture can be read"); return
    }
    var bad: [String] = []
    for c in cases {
        guard let y = (c["year"] as? NSNumber)?.intValue, let cc = Holidays.Country(rawValue: c["country"] as? String ?? ""),
              let want = c["days"] as? [[String]] else { bad.append("unreadable case"); continue }
        let region = c["region"] as? String
        let have = Holidays.days(y, cc, region: region).map { [$0.date, $0.id] }
        if have != want { bad.append("\(cc.rawValue)\(region.map { "-" + $0 } ?? "") \(y)") }
    }
    check(bad.isEmpty, "holidays: \(cases.count) cases of the fixture (\(bad.isEmpty ? "all equal" : bad.joined(separator: ", ")))")
    check(Holidays.iso(Holidays.easter(2285)) == "2285-03-22" && Holidays.iso(Holidays.easter(2038)) == "2038-04-25", "holidays: early and late Easter")
    check(Holidays.holiday(on: "2028-11-22", .DE, region: "SN")?.id == "repentance", "holidays: repentance day on 22 November when that is a Wednesday")
    check(Holidays.holiday(on: "2026-06-04", .DE, region: "BY")?.id == "corpus-christi" && Holidays.holiday(on: "2026-06-04", .DE) == nil,
          "holidays: a regional day only in its Land")
    let all = Holidays.Country.allCases.flatMap { Holidays.days(2027, $0, region: "BB") } + Holidays.regions.flatMap { Holidays.days(2027, .DE, region: $0) }
    check(all.allSatisfy { $0.name != $0.id }, "holidays: every day has a name")

    // freeze {"holidays": …} of a team file, as tests/x/team-holidays.sh checks the CLI.
    func rules(_ freeze: String) -> TeamRules.Rules { TeamRules.rules(for: "web", in: TeamRules.parse(Data("{\"freeze\":\(freeze)}".utf8))) }
    let y = Int(Holidays.iso(Date()).prefix(4))!
    let by = rules(#"{"holidays":"de-by"}"#), de = rules(#"[{"holidays":"DE","reason":"office closed"}]"#)
    check(by.problems.isEmpty && by.freeze.contains { $0.from == "\(y + 1)-01-06" && $0.to == $0.from } && !de.freeze.contains { $0.from == "\(y + 1)-01-06" }
          && de.problems.isEmpty && de.freeze.contains { $0.from == "\(y + 1)-12-25" }
          && de.freeze.allSatisfy { $0.reason == "office closed" }, "holidays: a team freeze of a Land's holidays")
    check([#"{"holidays":"DE-XX"}"#, #"{"holidays":true}"#, #"{"holidays":"DE","to":"2030-01-01"}"#, #"{"holidays":"US","tz":123}"#, #"{"holidays":"DE\n"}"#, #"{"holidays":"DE","reason":123}"#].allSatisfy { !rules($0).problems.isEmpty },
          "holidays: a team freeze that cannot be read is a problem of the file")
}
