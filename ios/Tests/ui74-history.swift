// Checks for the history list's logic (docs/IDEEN-74-ios-ui.md, part B, DeployHistoryView). Called once from main.swift.

import Foundation

func runUI74HistoryChecks() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func r(_ id: String, _ st: String, ago: Double?, done: Bool = true, sha: String? = nil, title: String? = nil) -> DeployRecord {
        DeployRecord(id: id, state: st, at: ago.map { now.addingTimeInterval(-$0) }, finishedAt: done ? ago.map { now.addingTimeInterval(-$0 + 60) } : nil, sha: sha, title: title)
    }

    check(HistoryRows.goBackBlock(offline: false, paused: false, building: false, working: false, neverDeployed: false) == nil, "history: going back offered")
    check(HistoryRows.goBackBlock(offline: true, paused: true, building: true, working: true, neverDeployed: true) == L("Offline: going back is off.", "Offline: Zurückgehen ist aus."),
          "history: offline is said first")
    check(HistoryRows.goBackBlock(offline: false, paused: true, building: false, working: false, neverDeployed: false) == L("The project is paused.", "Das Projekt ist pausiert."), "history: paused is a reason")

    let byId = HistoryInsight.describe(RollbackTarget(id: "d1", sha: nil), now: now)
    let bySha = HistoryInsight.describe(RollbackTarget(id: "d1", sha: "a1b2c3d4e5", title: "Fix the header", at: now.addingTimeInterval(-3 * 86_400)), now: now)
    check(byId.contains(L("the deploy before", "der Deploy davor")) && !byId.contains("d1") && bySha.contains("a1b2c3d ") && !bySha.contains("a1b2c3d4")
          && bySha.contains(L("“Fix the header”", "„Fix the header“")) && bySha.contains(L(", from ", ", vom ")), "history: the rollback target in words")

    let long = String(repeating: "x", count: 120)
    check(HistoryRows.shortTitle(long).count == 80 && HistoryRows.shortTitle(long).hasSuffix("…") && HistoryRows.shortTitle(" fix\nlogin ") == "fix login", "history: titles shortened to 80")
    check(HistoryRows.rollbackTitle(r("a", "READY", ago: 0, sha: "a1b2c3d4e5")) == L("Make a1b2c3d live again?", "a1b2c3d wieder live schalten?")
          && HistoryRows.rollbackTitle(r("a", "READY", ago: 0)) == L("Make this deploy live again?", "Diesen Deploy wieder live schalten?"), "history: the question names the commit")
    check(HistoryRows.rollbackButton(project: "shop-web").contains("shop-web"), "history: the button names the project")

    let old = r("old", "READY", ago: 45 * 86_400 + 100, title: long)
    let list = [r("new", "READY", ago: 100), r("mid", "ERROR", ago: 200), old]
    let text = HistoryRows.rollbackText(records: list, target: old, unlock: "Face ID", now: now)
    check(text.contains("45") && text.contains("Face ID") && text.contains("…") && !text.contains(long), "history: the message has the age in days and a short title (\(text))")
    check(text.hasSuffix(L("Asks for Face ID.", "Fragt nach Face ID.")), "history: how it is confirmed comes last")
    check(text.contains(plural(2, ("newer deploy is then no longer live.", "neuerer Deploy ist dann nicht mehr live."), ("newer deploys are then no longer live.", "neuere Deploys sind dann nicht mehr live."))),
          "history: the message counts the newer deploys")
    check(!HistoryRows.rollbackText(records: nil, target: list[0], unlock: "Face ID", now: now).contains("days"), "history: a young target has no age warning")
    check(HistoryRows.ageDays(old, now: now) == 45 && HistoryRows.ageDays(r("x", "READY", ago: nil), now: now) == nil, "history: age in whole days")

    let shas = [r("1", "READY", ago: 1, sha: "aaaaaaa111"), r("2", "READY", ago: 2, sha: "aaaaaaa111"), r("3", "READY", ago: 3, sha: "bbbbbbb222")]
    let sug = HistoryRows.suggestions(shas, query: "")
    check(sug.count == 4 && sug.contains("aaaaaaa") && sug.contains("bbbbbbb"), "history: suggestions are states and commits, each once")
    check(HistoryRows.suggestions(shas, query: "bb") == ["bbbbbbb"] && HistoryRows.suggestions(shas, query: "bbbbbbb").isEmpty, "history: suggestions follow the typing, not the exact word")

    check(HistoryRows.shownCount(shown: 15, total: 15) == nil && HistoryRows.shownCount(shown: 12, total: 15) == L("12 of 15 shown", "12 von 15 gezeigt"), "history: how many are shown")
    check(HistoryRows.stateIcon(r("a", "ERROR", ago: 1)) == "xmark.circle" && HistoryRows.stateIcon(r("a", "CANCELED", ago: 1)) == "stop.circle"
          && HistoryRows.stateIcon(r("a", "READY", ago: 1)) == "checkmark.circle" && HistoryRows.stateIcon(r("a", "BUILDING", ago: 1)) == "clock", "history: an icon per state")
    check(HistoryRows.running(r("a", "BUILDING", ago: 200, done: false)) && !HistoryRows.running(r("a", "READY", ago: 200)), "history: a running deploy")
    check(HistoryRows.runningFor(since: now.addingTimeInterval(-185), now: now) == L("running for 3 min", "läuft seit 3 min"), "history: running time in minutes")

    check(HistoryRows.perWeek(2.5, locale: Locale(identifier: "de_DE")) == "2,5" && HistoryRows.perWeek(2.5, locale: Locale(identifier: "en_US")) == "2.5", "history: per week in the app's language")
    check(HistoryRows.percent(0.12, locale: Locale(identifier: "en_US")) == "12%" && HistoryRows.percent(0.12, locale: Locale(identifier: "de_DE")).hasPrefix("12"),
          "history: a percentage in the app's language")
    check(HistoryRows.nothingShown(.failed) == L("No failed deploys", "Keine fehlgeschlagenen Deploys") && Set(HistoryFilter.allCases.map(HistoryRows.nothingShown)).count == 4, "history: an empty filter says what is missing")
    let todays = HistoryInsight.Day(day: now, items: [r("a", "READY", ago: 1), r("b", "ERROR", ago: 2)])
    check(HistoryRows.dayTitle(todays, now: now) == L("Today", "Heute") + " · " + plural(2, ("deploy", "Deploy"), ("deploys", "Deploys")) + ", " + L("1 failed", "1 fehlgeschlagen"), "history: today's heading with counts")
    check(HistoryRows.dayTitle(.init(day: now.addingTimeInterval(-86_400), items: []), now: now).hasPrefix(L("Yesterday", "Gestern"))
          && HistoryRows.dayTitle(.init(day: nil, items: []), now: now).hasPrefix(HistoryInsight.undatedTitle), "history: yesterday and undated headings")
    check(HistoryRows.highFailureRate(0.2) && !HistoryRows.highFailureRate(0.19), "history: from 20 % the failure rate is marked")
    check(HistoryRows.liveAnnouncement(project: "shop-web", record: r("a", "READY", ago: 1, sha: "a1b2c3d999")) == L("shop-web: a1b2c3d is live", "shop-web: a1b2c3d ist live"), "history: the rollback result said")

    check(HistoryRows.shareText(entries: [], waitingPRs: 0, waitingProjects: 0, demo: false) == L("Deploy Center: nothing waits", "Deploy Center: nichts wartet"), "history: no null sentence")
    let many = (1...25).map { "p\($0) (Vercel): failed" }
    let shared = HistoryRows.shareText(entries: many, waitingPRs: 3, waitingProjects: 2, demo: true)
    check(shared.components(separatedBy: "\n").count == 1 + 20 + 1 + 1 && shared.contains(L("… and 5 more", "… und 5 weitere")) && shared.hasSuffix(L("(demo data)", "(Demodaten)")),
          "history: the shared text is capped at 20 projects")
}
