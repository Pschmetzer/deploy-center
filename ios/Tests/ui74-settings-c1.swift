// Checks for docs/IDEEN-74-ios-ui.md, section C, first half (SettingsLogic.swift and what it uses). Called once from main.swift.

import Foundation

func runUI74SettingsC1Checks() {
    let at = Date(timeIntervalSince1970: 2_000_000_000)
    let offline = L("No connection to the internet.", "Keine Verbindung zum Internet.")

    // 1090: three offline answers become one line; one offline answer or a mix stays as it is.
    let off = ["Vercel", "Render", "GitHub"].map { KeyTestResult(host: $0, ok: false, text: offline, at: at) }
    let merged = KeyTestResult.merged(off)
    check(merged.count == 1 && merged[0].host.isEmpty && !merged[0].ok && merged[0].line.hasPrefix("Offline"), "ui74 c1: offline once, not three times")
    check(KeyTestResult.merged([off[0]]) == [off[0]], "ui74 c1: one offline answer stays")
    var mix = off; mix[1] = KeyTestResult(host: "Render", ok: true, text: "Workspaces: x", at: at)
    check(KeyTestResult.merged(mix).count == 3, "ui74 c1: a mix stays as it is")
    check(off[0].line == "Vercel: " + offline && merged[0].line == merged[0].text, "ui74 c1: the line names the host")

    // 1220, 1244: a refused key and an unknown team in words.
    let refused = SettingsLogic.testError(APIError(status: 401, message: ""))
    check(refused == L("Key refused: expired or revoked? Create a new one.", "Schlüssel abgelehnt: abgelaufen oder widerrufen? Erstelle einen neuen."), "ui74 c1: 401 says what to do")
    check(SettingsLogic.testError(APIError(status: 403, message: "x")) == refused, "ui74 c1: 403 too")
    check(SettingsLogic.testError(APIError(status: 404, message: "x"), teamLookup: true).contains("team_"), "ui74 c1: unknown team names the field")
    check(SettingsLogic.testError(APIError(status: 403, message: "x", rateLimited: true)) != refused, "ui74 c1: a spent limit is no refused key")
    check(SettingsLogic.testError(URLError(.notConnectedToInternet)) == offline, "ui74 c1: offline through explain")
    check(SettingsLogic.isRefused(APIError(status: 401, message: "")) && !SettingsLogic.isRefused(APIError(status: 500, message: "")), "ui74 c1: refused keys get a link")
    check(["Vercel", "Render", "GitHub"].allSatisfy { SettingsLogic.tokenPage($0)?.scheme == "https" } && SettingsLogic.tokenPage("x") == nil, "ui74 c1: token pages")

    // 1194, 1196: every problem at once, the title names a single field.
    let p = SettingsLogic.problems([.init(name: "Vercel token", value: "Bearer abc"), .init(name: "Team", value: "my-team", team: true),
                                    .init(name: "Render", value: "rnd_ok", render: true), .init(name: "Render", value: "ghp_x", render: true)])
    check(p.map(\.name) == ["Vercel token", "Team", "Render"], "ui74 c1: all problems collected")
    check(SettingsLogic.problemTitle(["Vercel token"]).contains("Vercel token") && SettingsLogic.problemTitle(["a", "b"]) == L("These keys look wrong", "Diese Schlüssel sehen falsch aus"),
          "ui74 c1: the title names the field")
    check(SettingsLogic.problemMessage(Array(p.prefix(1))) == p[0].why && SettingsLogic.problemMessage(p).components(separatedBy: "\n").count == 3, "ui74 c1: message per field")

    // 1247: every minute of the day survives the round trip, also on a daylight saving day.
    check((0..<1440).allSatisfy { SettingsLogic.minutes(of: SettingsLogic.clockDate(minutes: $0)) == $0 }, "ui74 c1: clock round trip")
    check(SettingsLogic.clockDate(minutes: -5) == SettingsLogic.clockDate(minutes: 0) && SettingsLogic.minutes(of: SettingsLogic.clockDate(minutes: 2000)) == 1439, "ui74 c1: clock clamps")

    // 1150, 1155: quiet hours.
    check(SettingsLogic.quietNote(from: 600, to: 600) == L("Same time: no quiet hours.", "Gleiche Zeit: keine Ruhezeit.")
          && SettingsLogic.quietNote(from: 1320, to: 420) == L("(until the next morning)", "(bis zum nächsten Morgen)")
          && SettingsLogic.quietNote(from: 60, to: 420) == nil, "ui74 c1: quiet note")
    check(SettingsLogic.summaryInQuiet(7 * 60, quietOn: true, from: 22 * 60, to: 8 * 60) && !SettingsLogic.summaryInQuiet(8 * 60, quietOn: true, from: 22 * 60, to: 8 * 60)
          && !SettingsLogic.summaryInQuiet(7 * 60, quietOn: false, from: 22 * 60, to: 8 * 60), "ui74 c1: summary in the quiet hours")

    // 1136: muted until, relative.
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 15))!
    let en = Locale(identifier: "en_US_POSIX")
    let today = SettingsLogic.mutedText(cal.date(byAdding: .hour, value: 2, to: now)!, now: now, calendar: cal, locale: en)
    let tomorrow = SettingsLogic.mutedText(cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 8))!, now: now, calendar: cal, locale: en)
    let later = SettingsLogic.mutedText(cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 8))!, now: now, calendar: cal, locale: en)
    check(today.hasPrefix(L("today", "heute")) && tomorrow.hasPrefix(L("tomorrow", "morgen")) && !later.hasPrefix(L("tomorrow", "morgen")) && later.contains("24"),
          "ui74 c1: muted until today, tomorrow, a date")

    // 1143: exactly one cause.
    check(SettingsLogic.backgroundCause(refreshAvailable: false, lowPower: true) == .refreshOff && SettingsLogic.backgroundCause(refreshAvailable: true, lowPower: true) == .lowPower
          && SettingsLogic.backgroundCause(refreshAvailable: true, lowPower: false) == nil, "ui74 c1: background cause")
    check(SettingsLogic.backgroundText(.refreshOff) != SettingsLogic.backgroundText(.lowPower), "ui74 c1: one sentence per cause")

    // 1166: the Live Activity error for a day.
    check(SettingsLogic.liveErrorShown(at: now, dismissed: false, now: now.addingTimeInterval(3600)) && !SettingsLogic.liveErrorShown(at: now, dismissed: true, now: now)
          && !SettingsLogic.liveErrorShown(at: now, dismissed: false, now: now.addingTimeInterval(25 * 3600)) && !SettingsLogic.liveErrorShown(at: nil, dismissed: false), "ui74 c1: live error for a day")

    // 1243, 1134, 1083.
    check(SettingsLogic.lines("a · b · c") == "a\nb\nc", "ui74 c1: lines instead of dots")
    check(SettingsLogic.badge(failed: true, off: true) == .none && SettingsLogic.badge(failed: true, off: false) == .failed && SettingsLogic.badge(failed: false, off: false) == .waiting,
          "ui74 c1: badge choice")
    check(KeyHealth.writeScopes(["repo", "read:org", "workflow"]) == ["repo", "workflow"] && KeyHealth.writeScopes([]).isEmpty, "ui74 c1: write scopes in one place")

    // 1092: teams by name.
    let teams = Vercel.teamList(["teams": [["id": "team_b", "name": "beta"], ["id": "team_a", "slug": "Alpha"], ["name": "no id"]]])
    check(teams.map(\.id) == ["team_a", "team_b"] && teams.map(\.name) == ["Alpha", "beta"] && Vercel.teamList(nil).isEmpty, "ui74 c1: team list sorted by name")

    // 1249: an unreadable history is no 0.
    let suite = "ios-tests-ui74-c1-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    check(NoteInbox.unreadIfReadable(d) == 0, "ui74 c1: no history is 0 unread")
    d.set(Data("not json".utf8), forKey: NoteInbox.defaultsKey)
    check(NoteInbox.unreadIfReadable(d) == nil, "ui74 c1: a damaged history is unknown")

    // 1212: Increase Contrast reaches 7:1.
    for (name, c) in [("warning", Contrast.highWarning), ("error", Contrast.highError), ("success", Contrast.highSuccess), ("active", Contrast.highActive)] {
        check(Contrast.ratio(c, Contrast.white) >= 7, "ui74 c1: high contrast \(name) reaches 7:1 on white")
    }

    // 1210: the search finds parts in either language.
    check(SettingsSection.matching("ruhe").contains(.quiet) && SettingsSection.matching("Quiet").contains(.quiet) && SettingsSection.matching("schlussel").contains(.keys)
          && SettingsSection.matching("face id").contains(.protection) && SettingsSection.matching("  ").isEmpty && SettingsSection.matching("zzzz").isEmpty,
          "ui74 c1: settings search")
    check(Set(SettingsSection.allCases.map(\.title)).count == SettingsSection.allCases.count, "ui74 c1: every part has its own title")
}
