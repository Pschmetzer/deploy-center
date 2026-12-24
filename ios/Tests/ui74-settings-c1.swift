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
    let p = SettingsLogic.problems([.init(name: "Vercel token", value: "Bearer abc"), .init(name: "Team", value: "my-team", kind: .team),
                                    .init(name: "Render", value: "rnd_ok", kind: .render), .init(name: "Render", value: "ghp_x", kind: .render)])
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
    check(SettingsLogic.badge(failed: true, off: false, approvals: true) == .approvals && SettingsLogic.badge(failed: false, off: true, approvals: true) == .none,
          "ui74 c1: the approvals count instead of the others")
    check(KeyHealth.writeScopes(["repo", "read:org", "workflow"]) == ["repo", "workflow"] && KeyHealth.writeScopes([]).isEmpty, "ui74 c1: write scopes in one place")
    check(KeyHealth.writeScopes(["admin:repo_hook", "delete:packages", "gist", "read:packages", "user:email", "write:discussion", "read:project"])
          == ["admin:repo_hook", "delete:packages", "gist", "write:discussion"], "ui74 c1: every scope that can change something")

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

/// "Data of this app" (IDEEN-74 ui 1253–1309): AppDataLogic.swift, the diagnostics switches, undoing an import.
func runUI74AppDataC1Checks() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let day = cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 23))!
    check(AppDataLogic.exportName(day, calendar: cal) == "deploy-center-settings-2026-03-09", "ui74 c1 data: file name with the date")
    check(AppDataLogic.isStale(day, now: day.addingTimeInterval(25 * 3600)) && !AppDataLogic.isStale(day, now: day.addingTimeInterval(3600)), "ui74 c1 data: older than a day")
    check(AppDataLogic.clearedText(freed: 1_500_000, locale: Locale(identifier: "en_US_POSIX")).contains("1.4 MB"), "ui74 c1 data: freed size")
    check(AppDataLogic.clock(7 * 60) == "07:00" && AppDataLogic.clock(1439) == "23:59", "ui74 c1 data: clock")

    var f = SettingsFile(); f.pins = ["vercel:shop-web"]; f.quietOn = true; f.quietFrom = 22 * 60; f.quietTo = 7 * 60
    let t = AppDataLogic.importText(f)
    check(t.hasPrefix(f.summary.text) && t.contains("22:00–07:00"), "ui74 c1 data: import question names the quiet hours")
    f.quietOn = false
    check(AppDataLogic.importText(f) == f.summary.text, "ui74 c1 data: no quiet hours when they are off")

    check(AppDataLogic.nothingSaved(listSaved: false, histories: 0, recent: 0, pins: 0, hidden: 0, muted: 0, notes: 0, logs: 0)
          && !AppDataLogic.nothingSaved(listSaved: true, histories: 0, recent: 0, pins: 0, hidden: 0, muted: 0, notes: 0, logs: 0)
          && !AppDataLogic.nothingSaved(listSaved: false, histories: 0, recent: 0, pins: 0, hidden: 0, muted: 0, notes: 1, logs: 0), "ui74 c1 data: nothing saved")

    // Reset: settings back to default, keys and protection stay.
    let suite = "ios-tests-ui74-c1-data-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    d.set(true, forKey: QuietHours.onKey); d.set(true, forKey: MorningSummary.onKey); d.set("name", forKey: ListSort.defaultsKey)
    d.set(true, forKey: "lockOnOpen"); d.set(true, forKey: "maskNames"); d.set(["vercel:shop-web"], forKey: Pins.defaultsKey)
    AppDataLogic.reset(d)
    check(d.object(forKey: QuietHours.onKey) == nil && d.object(forKey: MorningSummary.onKey) == nil && d.object(forKey: ListSort.defaultsKey) == nil,
          "ui74 c1 data: reset clears the settings")
    check(d.bool(forKey: "lockOnOpen") && d.bool(forKey: "maskNames") && Pins.all(d) == ["vercel:shop-web"], "ui74 c1 data: reset keeps protection and pins")
    check(!AppDataLogic.resetKeys.contains { $0.lowercased().contains("token") || ["lockOnOpen", "maskNames", "biometricsOnly"].contains($0) },
          "ui74 c1 data: reset never names a key or a protecting switch")

    // Undo of an import: exactly the state before, also fields that were not set.
    d.set(["render:api-core"], forKey: Pins.defaultsKey); d.removeObject(forKey: QuietHours.onKey); d.set(5, forKey: UndoWindow.key)
    let before = SettingsFile.current(d)
    var file = SettingsFile(); file.pins = ["vercel:shop-web"]; file.quietOn = true; file.undoSeconds = 10
    file.apply(d)
    check(Pins.all(d) == ["vercel:shop-web"] && d.bool(forKey: QuietHours.onKey) && d.integer(forKey: UndoWindow.key) == 10, "ui74 c1 data: import applied")
    before.restore(d)
    check(Pins.all(d) == ["render:api-core"] && d.object(forKey: QuietHours.onKey) == nil && d.integer(forKey: UndoWindow.key) == 5, "ui74 c1 data: undo puts back the state before")

    // Diagnostics: the switches as yes/no and numbers, nothing when not given.
    var facts = Diagnostics.Facts(version: "1.0", build: "1", system: "iOS 27", language: "en", projects: 0, failed: 0, waiting: 0, histories: 0, pins: 0,
                                  hidden: 0, listAt: nil, offline: false, demo: false, vercelKey: false, renderKey: false, githubKey: false, errors: [], cacheBytes: 0)
    check(!Diagnostics.report(facts).contains("Settings:"), "ui74 c1 data: no settings line without the facts")
    facts.lockOn = true; facts.lockGraceMinutes = 5; facts.notify = true; facts.backgroundMinutesAgo = 12; facts.device = "iPhone"
    let r = Diagnostics.report(facts)
    check(r.contains("Settings: lock yes (after 5 min), strict keys no, notifications yes, background check 12 min ago, Low Power Mode no, iPhone"), "ui74 c1 data: settings line")
}
