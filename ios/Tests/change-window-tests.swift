// Checks of ios/App/ChangeWindow.swift and ChangeNote.swift (IDEEN-74 L): the next open time, freeze notes, team time,
// the calendar file and the change note template. Made-up projects only. Called from main.swift; ios/Tests/team-rules.sh
// runs them alone (also on Linux).

import Foundation

func runChangeWindowTests() {
    let iso = ISO8601DateFormatter()
    func at(_ s: String) -> Date { iso.date(from: s)! }
    let utc = TimeZone(identifier: "UTC")!, berlin = TimeZone(identifier: "Europe/Berlin")!
    let tueThu = [TeamRules.Window(days: ["tue", "thu"], from: "10:00", to: "12:00", tz: "Europe/Berlin", dates: nil)]
    let yearEnd = TeamRules.Freeze(from: "2026-12-21", to: "2027-01-04", reason: "Year end", tz: "Europe/Berlin")

    // Next window (889)
    let wed = at("2026-12-16T12:00:00Z")   // Wednesday 13:00 in Berlin
    check(ChangeWindow.nextOpen(windows: tueThu, freezes: [], now: wed, local: utc) == at("2026-12-17T09:00:00Z"), "next window: Thursday 10:00 Berlin")
    check(ChangeWindow.nextOpen(windows: tueThu, freezes: [], now: at("2026-12-17T09:30:00Z"), local: utc) == at("2026-12-17T09:30:00Z"), "next window: inside one, now")
    check(ChangeWindow.nextOpen(windows: tueThu, freezes: [yearEnd], now: at("2026-12-18T12:00:00Z"), local: utc, days: 30) == at("2027-01-05T09:00:00Z"),
          "next window: after the freeze, the first Tuesday")
    check(ChangeWindow.nextOpen(windows: nil, freezes: [yearEnd], now: at("2026-12-22T12:00:00Z"), local: utc, days: 30) == at("2027-01-04T23:00:00Z"),
          "next window: no window, the end of the freeze (its last day included)")
    check(ChangeWindow.nextOpen(windows: tueThu, freezes: [yearEnd], now: at("2026-12-18T12:00:00Z"), local: utc) == nil, "next window: none within 8 days")
    check(ChangeWindow.saysNext(at("2026-12-17T09:00:00Z"), now: wed, zone: berlin) == "next window Thu 10:00", "next window: said in this phone's zone")
    check(ChangeWindow.saysNext(wed, now: wed).contains("open now") && ChangeWindow.saysNext(nil, now: wed).contains("8 days"), "next window: now, none")
    let overnight = [TeamRules.Window(days: ["fri"], from: "22:00", to: "02:00", tz: "UTC", dates: nil)]
    check(ChangeWindow.nextOpen(windows: overnight, freezes: [], now: at("2026-12-19T01:00:00Z"), local: utc) == at("2026-12-19T01:00:00Z"), "next window: over midnight, the morning after")

    // Freeze notes (886, 887, 938)
    let soon = ChangeWindow.startingSoon([yearEnd], now: at("2026-12-20T22:30:00Z"))
    check(soon == yearEnd, "freeze soon: it starts within the hour (midnight Berlin)")
    check(ChangeWindow.startingSoon([yearEnd], now: at("2026-12-20T21:30:00Z")) == nil, "freeze soon: not 1.5 h before")
    check(ChangeWindow.startingSoon([yearEnd], now: at("2026-12-22T10:00:00Z")) == nil, "freeze soon: not while it holds")
    let n = ChangeWindow.noteStarting(yearEnd, now: at("2026-12-20T22:30:00Z"), zone: berlin)
    check(n.title == "Deploy freeze in 30 min (Year end)" && n.body.contains("Mon 00:00"), "freeze soon: the note")
    check(ChangeWindow.endedSince([yearEnd], since: at("2027-01-04T22:00:00Z"), now: at("2027-01-04T23:30:00Z")) == yearEnd, "freeze over: since the last look")
    check(ChangeWindow.endedSince([yearEnd], since: at("2027-01-05T00:00:00Z"), now: at("2027-01-05T01:00:00Z")) == nil, "freeze over: not twice")
    check(ChangeWindow.noteEnded(yearEnd, waiting: 3).body.hasPrefix("3 projects wait") && ChangeWindow.noteEnded(yearEnd, waiting: 1).body.hasPrefix("1 project waits"),
          "freeze over: the number waiting")
    check(ChangeWindow.noteEnded(yearEnd, waiting: 0).body == "Nothing waits to go live.", "freeze over: nothing waiting")
    let hit = FreezeBreach.Hit(entry: .init(at: "2026-12-22T10:00:00Z", platform: "vercel", name: "shop-web", result: "live"), freeze: "freeze: Year end")
    check(ChangeWindow.noteBreach(hit).title == "Deploy inside a freeze: shop-web" && ChangeWindow.noteBreach(hit).body.contains("(Year end)"), "freeze breach: the note")

    // Source and team time (919, 920)
    check(ChangeWindow.says(.mdm).contains("MDM") && ChangeWindow.says(.team).contains("deploy-center.json") && !ChangeWindow.says(.mac).isEmpty, "freeze source: named")
    let ny = TimeZone(identifier: "America/New_York")!
    check(ChangeWindow.zoneHint(team: "Europe/Berlin", device: ny, at: wed) == "Times are Europe/Berlin (team time); here it is 6 h earlier.", "team time: earlier here")
    check(ChangeWindow.zoneHint(team: "America/New_York", device: berlin, at: wed)?.hasSuffix("6 h later.") == true, "team time: later here")
    check(ChangeWindow.zoneHint(team: "Europe/Berlin", device: berlin, at: wed) == nil && ChangeWindow.zoneHint(team: "Nowhere/City", device: berlin, at: wed) == nil, "team time: same zone or unknown")
    check(ChangeWindow.zoneHint(team: "Asia/Kolkata", device: utc, at: wed)?.contains("5.5 h") == true, "team time: half hours")
    check(ChangeWindow.endText(yearEnd, device: berlin, german: false) == "Mon 23:59", "freeze end: the last minute, here")
    check(ChangeWindow.endText(yearEnd, device: ny, german: false) == "Mon 17:59 (Mon 23:59 Europe/Berlin)", "freeze end: with the team's time")
    // Summer time on the way (921): a window in Berlin the week of the change keeps 10:00 local.
    check(ChangeWindow.nextOpen(windows: tueThu, freezes: [], now: at("2027-03-27T12:00:00Z"), local: utc) == at("2027-03-30T08:00:00Z"), "next window: after the switch to summer time")

    // Calendar file (891)
    let ics = ChangeWindow.ics(windows: tueThu, freezes: [yearEnd], now: wed, local: utc, days: 14)
    check(ics.hasPrefix("BEGIN:VCALENDAR\r\n") && ics.hasSuffix("END:VCALENDAR\r\n"), "calendar: a calendar, CRLF")
    check(ics.components(separatedBy: "SUMMARY:Deploy window").count - 1 == 1, "calendar: only Thursday 17th; the windows inside the freeze are left out")
    check(ics.contains("DTSTART:20261220T230000Z") && ics.contains("DTEND:20270104T230000Z"), "calendar: the freeze in UTC, its last day included")
    check(ics.contains("SUMMARY:Deploy freeze (Year end)") && ics.contains("DTSTART:20261217T090000Z"), "calendar: freeze title, window in UTC")
    let long = ics.components(separatedBy: "\r\n").filter { $0.utf8.count > 75 }
    check(long.isEmpty, "calendar: lines folded \(long)")

    // Change note (926–930)
    check(ChangeNote.fill("{project} at {sha}: {unknown} {", ["project": "shop-web", "sha": "abc1234"]) == "shop-web at abc1234: {unknown} {", "template: unknown placeholder stays")
    check(ChangeNote.fill("{a}", ["a": "{b}", "b": "x"]) == "{b}", "template: a value is not read again")
    check(ChangeNote.fill("{{project}} }", ["project": "p"]) == "{p} }", "template: braces around stay")
    check(ChangeNote.fill("", [:]).isEmpty && ChangeNote.fill("{", [:]) == "{" && ChangeNote.fill("}{", [:]) == "}{", "template: odd input, no crash")
    let c = ChangeNote.Change(project: "shop-web", sha: "abcdef1234", commits: ["Fix cart\ntotal", "Bump lib"], changeClass: "normal",
                              risk: "medium", approvers: ["dev-two"], ticket: "SHOP-12")
    let note = ChangeNote.note(c)
    check(note.hasPrefix("Change: shop-web at abcdef1 (2 commits)") && note.contains("Class: normal, risk medium") && note.contains("Approved by: dev-two"),
          "change note: the default")
    check(note.contains("- Fix cart total") && note.contains("Ticket: SHOP-12"), "change note: commits on one line each")
    check(ChangeNote.note(c, template: "[{class}] {project} {ticket} {missing}") == "[normal] shop-web SHOP-12 {missing}", "change note: the team's template")
    check(ChangeNote.note(c, template: "   ") == note && ChangeNote.note(c, template: String(repeating: "x", count: 5000)) == note, "change note: empty or too long template, the default")
    check(ChangeNote.note(.init(project: "p", sha: "1")).contains("Approved by: none"), "change note: no approvers")
    let tf = TeamRules.parse(Data(#"{"changeNoteTemplate": "[{class}] {project}"}"#.utf8))
    check(tf.problems.isEmpty && ChangeNote.note(c, template: tf.changeNoteTemplate) == "[normal] shop-web", "change note: changeNoteTemplate from the team file")
    check(!TeamRules.parse(Data(#"{"changeNoteTemplate": 3}"#.utf8)).problems.isEmpty, "change note: a template that is not text is a problem")
    let w = TeamRules.Window(days: ["tue", "thu"], from: "10:00", to: "12:00", tz: "Europe/Berlin", dates: nil)
    check(ChangeNote.maintenance(w, german: false) == "Maintenance Tue, Thu 10:00–12:00 (Europe/Berlin): deploys may cause short interruptions.", "status page: English")
    check(ChangeNote.maintenance(w, german: true) == "Wartung Di, Do 10:00–12:00 (Europe/Berlin): Deploys können kurz unterbrechen.", "status page: German")
}
