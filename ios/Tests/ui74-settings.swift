// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part settings. Called once from main.swift.

import Foundation
import Security

func runUI74SettingsChecks() {
    // Lock grace and undo window: longer choices.
    check(LockGrace.choices == [0, 1, 5, 15], "ui74 settings: lock grace offers 15 minutes")
    let since = Date(timeIntervalSince1970: 1_000_000)
    check(!LockGrace.expired(since: since, now: since.addingTimeInterval(14 * 60), minutes: 15)
          && LockGrace.expired(since: since, now: since.addingTimeInterval(15 * 60), minutes: 15), "ui74 settings: lock grace of 15 minutes")
    check(UndoWindow.choices == [0, 5, 10] && UndoWindow.steps(10) == 40, "ui74 settings: undo window offers 10 s")
    check(UndoWindow.steps(5, assistive: true) == 60 && UndoWindow.steps(20, assistive: true) == 80 && UndoWindow.steps(0, assistive: true) == 0, "ui74 settings: longer undo window with VoiceOver")

    // Setup steps: names and back.
    check(SetupStep.connect.previous == nil && SetupStep.test.previous == .connect && SetupStep.notifications.previous == .widgets,
          "ui74 settings: setup step before")
    check(Set(SetupStep.allCases.map(\.title)).count == SetupStep.count && SetupStep.allCases.allSatisfy { !$0.title.isEmpty },
          "ui74 settings: every setup step has its own name")

    // Diagnostics.
    do {
        let base = Diagnostics.Facts(version: "1.0", build: "1", system: "iOS 27", language: "en", projects: 3, failed: 0, waiting: 0, histories: 0, pins: 0,
                                     hidden: 0, listAt: nil, offline: false, demo: false, vercelKey: false, renderKey: false, githubKey: false,
                                     errors: [], cacheBytes: 0)
        check(Diagnostics.report(base).contains("List read: never (no key or not loaded yet)"), "ui74 settings: diagnostics explain 'never'")
        var f = base
        f.errors = ["Vercel: shop-web 401", "Render: api-core timeout", "Vercel: 500", "api-core: odd"]
        let r = Diagnostics.report(f)
        check(r.contains("Errors: 4 (Vercel 2, Render 1)") && !r.contains("shop-web") && !r.contains("api-core") && !r.contains("GitHub 0"),
              "ui74 settings: diagnostics count errors per host, no text")
        check(Diagnostics.errorsByHost(["GitHub: 403", "x"]).map(\.host) == ["GitHub"] && Diagnostics.errorsByHost([]).isEmpty,
              "ui74 settings: errors by host")
        f.cacheBytes = 1_500_000
        check(Diagnostics.report(f).contains("Cache: 1.4 MB"), "ui74 settings: report size in POSIX format")
        let de = Locale(identifier: "de_DE"), en = Locale(identifier: "en_US_POSIX")
        check(Diagnostics.size(1_500_000, locale: de) == "1,4 MB" && Diagnostics.size(1_500_000, locale: en) == "1.4 MB",
              "ui74 settings: size with the decimal separator of the language")
        check(Diagnostics.size(0, locale: en) == "0 B" && Diagnostics.size(1023, locale: en) == "1023 B" && Diagnostics.size(1024, locale: en) == "1 KB"
              && Diagnostics.size(999 * 1024, locale: en) == "999 KB" && Diagnostics.size(1000 * 1024, locale: en) == "1.0 MB"
              && Diagnostics.size(1023 * 1024, locale: en) == "1.0 MB" && Diagnostics.size(-5, locale: en) == "0 B",
              "ui74 settings: size thresholds (from 1000 KB on in MB)")
    }

    // Settings file: evening summary, undo window, vibration, summary.
    do {
        let suite = "ios-tests-ui74-settings-\(UUID().uuidString)", other = suite + "-b"
        let a = UserDefaults(suiteName: suite)!, b = UserDefaults(suiteName: other)!
        defer { a.removePersistentDomain(forName: suite); b.removePersistentDomain(forName: other) }
        a.set(true, forKey: EveningSummary.onKey); a.set(19 * 60, forKey: EveningSummary.timeKey)
        a.set(10, forKey: UndoWindow.key); a.set(false, forKey: SettingsFile.hapticsOffKey)
        a.set("made-up-vercel-key", forKey: "vercelToken"); a.set("made-up-github-token", forKey: "githubToken")
        let data = try! SettingsFile.current(a).data()
        let text = String(decoding: data, as: UTF8.self)
        check(!text.contains("made-up-vercel-key") && !text.contains("made-up-github-token") && !text.lowercased().contains("token"),
              "ui74 settings: the settings file holds no key")
        b.set(true, forKey: SettingsFile.hapticsOffKey)
        try! SettingsFile.read(data).apply(b)
        check(b.bool(forKey: EveningSummary.onKey) && b.integer(forKey: EveningSummary.timeKey) == 19 * 60, "ui74 settings: evening summary moves along")
        check(b.integer(forKey: UndoWindow.key) == 10 && !b.bool(forKey: SettingsFile.hapticsOffKey), "ui74 settings: undo window and vibration move along")

        // Import only lengthens the wait and only switches vibration on.
        let c = UserDefaults(suiteName: suite + "-c")!
        defer { c.removePersistentDomain(forName: suite + "-c") }
        c.set(10, forKey: UndoWindow.key); c.set(false, forKey: SettingsFile.hapticsOffKey)
        var shorter = SettingsFile(); shorter.undoSeconds = 0; shorter.vibrate = false
        shorter.apply(c)
        check(c.integer(forKey: UndoWindow.key) == 10 && !c.bool(forKey: SettingsFile.hapticsOffKey), "ui74 settings: import never shortens the wait or stops vibration")
        var longer = SettingsFile(); longer.undoSeconds = 5
        c.set(0, forKey: UndoWindow.key); longer.apply(c)
        check(c.integer(forKey: UndoWindow.key) == 5, "ui74 settings: import lengthens the wait")

        func problem(_ json: String) -> SettingsFile.Problem? {
            do { _ = try SettingsFile.read(Data(json.utf8)); return nil } catch { return error as? SettingsFile.Problem }
        }
        let head = #"{"format":"deploy-center-ios-settings","version":1"#
        check(problem(head + #","eveningTime":1440}"#) == .invalid && problem(head + #","undoSeconds":7}"#) == .invalid
              && problem(head + #","eveningTime":1080,"undoSeconds":5,"vibrate":true}"#) == nil, "ui74 settings: evening time and undo window are checked")

        var s = SettingsFile()
        check(s.summary == SettingsFile.Summary() && s.summary.text == L("No settings", "Keine Einstellungen"), "ui74 settings: summary of an empty file")
        s.pins = ["vercel:shop-web", "render:api-core"]; s.mutedProjects = ["render:api-core"]; s.projectNotes = ["vercel:shop-web": "x"]
        s.quietOn = true; s.quietFrom = 60; s.eveningOn = false
        check(s.summary == SettingsFile.Summary(pins: 2, muted: 1, notes: 1, settings: 3), "ui74 settings: summary counts")
        check(s.summary.text == L("2 pinned projects, 1 muted project, 1 note, 3 settings",
                                  "2 angeheftete Projekte, 1 stummes Projekt, 1 Notiz, 3 Einstellungen"), "ui74 settings: summary text")
    }

    // MARK: Rest of the cloud points (1151, 1225): quiet hours
    check(QuietHours.isEmpty(from: 600, to: 600) && !QuietHours.isEmpty(from: 1320, to: 420), "ui74 settings: quiet hours empty")
    check(QuietHours.crossesMidnight(from: 1320, to: 420) && !QuietHours.crossesMidnight(from: 60, to: 420) && !QuietHours.crossesMidnight(from: 600, to: 600), "ui74 settings: quiet hours past midnight")
    var qcal = Calendar(identifier: .gregorian); qcal.timeZone = TimeZone(identifier: "UTC")!
    func qat(_ day: Int, _ h: Int) -> Date { qcal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h))! }   // 19 Dec 2026 is a Saturday
    let qd = UserDefaults(suiteName: "ios-tests-ui74-quiet-\(UUID().uuidString)")!
    qd.set(true, forKey: QuietHours.onKey); qd.set(22 * 60, forKey: QuietHours.fromKey); qd.set(7 * 60, forKey: QuietHours.toKey)
    check(!QuietHours.active(now: qat(19, 12), qd, calendar: qcal) && QuietHours.active(now: qat(19, 23), qd, calendar: qcal), "ui74 settings: weekend off by default")
    qd.set(true, forKey: QuietHours.weekendKey)
    check(QuietHours.active(now: qat(19, 12), qd, calendar: qcal) && QuietHours.active(now: qat(20, 0), qd, calendar: qcal) && QuietHours.active(now: qat(20, 23), qd, calendar: qcal),
          "ui74 settings: weekend quiet Saturday and Sunday")
    check(!QuietHours.active(now: qat(21, 12), qd, calendar: qcal) && QuietHours.active(now: qat(21, 6), qd, calendar: qcal) && !QuietHours.active(now: qat(18, 12), qd, calendar: qcal),
          "ui74 settings: weekend ends Monday 0:00, the night stays quiet")
    qd.set(false, forKey: QuietHours.onKey)
    check(!QuietHours.active(now: qat(19, 12), qd, calendar: qcal), "ui74 settings: weekend only with quiet hours on")

    // MARK: Rest of the cloud points (1197, 1198, 1199): keys in the wrong shape
    check(TokenShape.problem("rnd_abcdef", kind: .vercel) == L("That looks like a Render key. It belongs in the Render field.", "Das sieht nach einem Render-Schlüssel aus. Er gehört ins Render-Feld.")
          && TokenShape.problem("ghp_abcdef", kind: .render)?.contains("GitHub") == true && TokenShape.problem("github_pat_abc", kind: .render) != nil
          && TokenShape.problem("ghp_abcdef", kind: .vercel) == nil && TokenShape.problem("rnd_abcdef", kind: .render) == nil, "ui74 settings: a key in the wrong field")
    check(["ghp_a", "github_pat_a", "gho_a", String(repeating: "a1", count: 20)].allSatisfy { TokenShape.problem($0, kind: .github) == nil }
          && TokenShape.problem("abcdef", kind: .github) != nil && TokenShape.problem("rnd_abc", kind: .github)?.contains("Render") == true,
          "ui74 settings: the shape of a GitHub token")
    check(Keychain.reason(errSecInteractionNotAllowed) == L("The device was locked.", "Das Gerät war gesperrt.") && Keychain.reason(-50).contains("-50"),
          "ui74 settings: the keychain's cause in words")
    check(TokenShape.problem("Bearer rnd_abcdef", kind: .render) == L("Remove “Bearer ” before the key.", "Entferne „Bearer “ vor dem Schlüssel.")
          && TokenShape.problem("bearer abc", kind: .vercel) != nil, "ui74 settings: Bearer copied along")
    let quoted = L("Remove the quotation marks around the key.", "Entferne die Anführungszeichen um den Schlüssel.")
    check(TokenShape.problem("\"rnd_abcdef\"", kind: .render) == quoted && TokenShape.problem("“abcdef”", kind: .vercel) == quoted
          && TokenShape.problem("'abcdef", kind: .vercel) == quoted && TokenShape.problem("ab'cd", kind: .vercel) == nil, "ui74 settings: quotation marks around the key")
    let link = TokenShape.problem("deploycenter-link:eyJhIjoxfQ", kind: .vercel)
    check(link != nil && link?.contains("deploycenter-link") == false && TokenShape.problem(" deploycenter-link:x ", kind: .render) == link, "ui74 settings: the Mac's code in a key field, not repeated")

    // MARK: Rest of the cloud points (1213): dark mode contrast
    for (name, c) in [("warning", Contrast.darkWarning), ("error", Contrast.darkError), ("success", Contrast.darkSuccess), ("active", Contrast.darkActive)] {
        check(Contrast.ratio(c, Contrast.darkCell) >= 4.5 && Contrast.ratio(c, Contrast.RGB(r: 0, g: 0, b: 0)) >= 4.5, "ui74 settings: dark \(name) text reaches 4.5:1 on a grouped cell and black")
    }
}
