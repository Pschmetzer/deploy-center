// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part detail. Called once from main.swift.

import Foundation

func runUI74DetailChecks() {
    let d0 = Date(timeIntervalSince1970: 1_800_000_000)
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    func r(_ id: String, _ st: String, _ at: Double?, _ dur: Double = 60, title: String? = nil, sha: String? = nil) -> DeployRecord {
        DeployRecord(id: id, state: st, at: at.map { d0.addingTimeInterval($0) }, finishedAt: at.map { d0.addingTimeInterval($0 + dur) }, sha: sha, title: title)
    }

    // PendingInfo: sha, unknown author, co-authors, spoken diff
    let newest: [JSON] = [
        ["sha": "aaa111", "commit": ["message": "Add cart\n\nCo-authored-by: Kim Lee <kim@example.com>\nCo-authored-by: Bo <bo@example.com>", "author": ["name": "Bo"], "committer": ["date": "2026-12-01T10:00:00Z"]]],
        ["sha": "bbb222", "commit": ["message": "Fix login"]],
    ]
    let pi = PendingInfo.parse(["files": [["additions": 3, "deletions": 1]]], newest: newest)!
    check(pi.commits.map { $0.sha ?? "" } == ["bbb222", "aaa111"], "pending: commits carry their sha")
    check(pi.commits[0].author == L("unknown", "unbekannt") && !pi.commits.contains { $0.author == "?" }, "pending: an unknown author is a word, not ?")
    check(pi.commits[1].coAuthors == ["Kim Lee", "Bo"] && PendingInfo.coAuthors("x\nco-authored-by: A <a@example.com>\nCo-authored-by: A <a@example.com>") == ["A"]
          && PendingInfo.coAuthors("plain") == nil, "pending: co-authors from trailers, each once")
    check(pi.authors.contains("Kim Lee") && pi.authors.filter { $0 == "Bo" }.count == 1, "pending: co-authors count as authors, the author once")
    let old = PendingInfo(commits: [.init(author: "Bo", at: nil, title: "a")], files: 0, additions: 0, deletions: 0, filesCapped: false)
    check(old.authors == ["Bo"] && old.diffSpoken == nil, "pending: commits without new fields, no diff")
    let big = PendingInfo(commits: [], files: 12, additions: 340, deletions: 58, filesCapped: false)
    check(big.diffSpoken == L("12 files, 340 lines added, 58 removed", "12 Dateien, 340 Zeilen hinzugefügt, 58 entfernt"), "pending: diff spoken in words")
    let capped = PendingInfo(commits: [], files: 300, additions: 1, deletions: 0, filesCapped: true)
    check(capped.diffSpoken?.hasPrefix(L("more than 300 files", "mehr als 300 Dateien")) == true && capped.diffSpoken?.contains(L("1 line added", "1 Zeile hinzugefügt")) == true, "pending: capped diff spoken")
    if let data = try? JSONEncoder().encode(old), let back = try? JSONDecoder().decode(PendingInfo.self, from: data) { check(back == old, "pending: still Codable") } else { check(false, "pending: still Codable") }
    let legacy = #"{"commits":[{"author":"Bo","title":"a"}],"files":0,"additions":0,"deletions":0,"filesCapped":false}"#
    check((try? JSONDecoder().decode(PendingInfo.self, from: Data(legacy.utf8)))?.commits.first?.sha == nil, "pending: a cache from before decodes")

    // RiskHint
    check(RiskHint.hints(titles: ["Drop table sessions"], pending: 1) == [.migration] && RiskHint.hints(titles: ["run db:migrate"], pending: 1) == [.migration]
          && RiskHint.hints(titles: ["prisma migrate dev"], pending: 1) == [.migration] && RiskHint.hints(titles: ["knex seed"], pending: 1) == [.migration], "risk: more migration words")
    check(RiskHint.hints(titles: ["Add secretary-page"], pending: 1).isEmpty && RiskHint.hints(titles: ["Rotate secret"], pending: 1) == [.env]
          && RiskHint.hints(titles: ["Set config var for mail"], pending: 1) == [.env] && RiskHint.hints(titles: ["New API key for maps"], pending: 1) == [.env]
          && RiskHint.hints(titles: ["Update .env.example"], pending: 1) == [.env], "risk: env words as whole words")
    check(RiskHint.hints(titles: ["rollback: cart"], pending: 1) == [.revert] && RiskHint.hints(titles: ["Undo header change"], pending: 1) == [.revert]
          && RiskHint.hints(titles: ["Fix undo button"], pending: 1).isEmpty, "risk: rollback and undo are reverts")
    check(RiskHint.hints(titles: ["Bump next from 14.1 to 14.2"], pending: 1) == [.dependencies] && RiskHint.hints(titles: ["chore(deps): update react"], pending: 1) == [.dependencies]
          && RiskHint.hints(titles: ["Update dependency eslint to v9"], pending: 1) == [.dependencies], "risk: dependency upgrades")
    check(RiskHint.hints(titles: ["feat!: new API"], pending: 1) == [.breaking] && RiskHint.hints(titles: ["refactor(api)!: drop v1"], pending: 1) == [.breaking]
          && RiskHint.hints(titles: ["docs: BREAKING CHANGE note"], pending: 1) == [.breaking] && RiskHint.hints(titles: ["feat: new API"], pending: 1).isEmpty, "risk: breaking changes")
    check(RiskHint.migration.text == L("A title mentions a migration: check that the database is migrated first.", "Ein Titel nennt eine Migration: erst prüfen, ob die Datenbank migriert ist.")
          && RiskHint.dependencies.text == L("A title upgrades dependencies.", "Ein Titel aktualisiert Abhängigkeiten.")
          && RiskHint.breaking.text == L("A title marks a breaking change.", "Ein Titel kennzeichnet eine inkompatible Änderung."), "risk: texts")

    // whyNotLive texts, eta
    var w = PhoneProject(provider: .render, id: "p", name: "shop-web"); w.liveSha = "a"; w.headSha = "b"; w.deployable = true
    w.liveState = "build_failed"; w.latestState = "build_failed"
    check(w.failed && w.whyNotLive?.contains(L("Open the log for the cause", "Ursache im Log ansehen")) == true, "why not live: failed names the log")
    check(PhoneProject.pausedReason == L("The service is paused. Resume it to deploy.", "Der Dienst ist pausiert. Zum Deployen erst fortsetzen."), "why not live: paused names the next step")
    var wa = PhoneProject(provider: .vercel, id: "v", name: "shop-web"); wa.liveSha = "a"; wa.headSha = "b"; wa.deployable = true; wa.autoDeploy = true
    check(wa.whyNotLive == L("Auto-deploy is on, but no build was seen for the newest commit. An ignored build step may have skipped it.",
                             "Auto-Deploy ist an, aber für den neuesten Commit gab es keinen Build. Ein übersprungener Build-Schritt kann der Grund sein."), "why not live: short auto-deploy text")
    let builds = [r("1", "READY", 0, 120), r("2", "READY", 1000, 120), r("3", "READY", 2000, 120)]
    let start = utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: 10))!
    check(DeployPlan.eta(records: builds, started: start, now: start.addingTimeInterval(30), calendar: utc) == L("ready around 14:12", "fertig gegen 14:12"), "plan: eta as a clock time")
    check(DeployPlan.eta(records: builds, started: start, now: start.addingTimeInterval(500), calendar: utc) == nil && DeployPlan.eta(records: nil, started: start, now: start, calendar: utc) == nil, "plan: no eta when overdue or unknown")

    // HistoryFilter, CSV, duration
    let rs = [r("1", "READY", 0), r("2", "ERROR", 100), r("3", "CANCELED", 200), r("4", "cancelled", 300)]
    check(HistoryFilter.canceled.apply(rs).map(\.id) == ["3", "4"] && HistoryFilter.allCases.count == 4 && HistoryFilter.canceled.title == L("Canceled", "Abgebrochen"), "filter: canceled")
    let lcsv = HistoryFilter.csv([r("1", "READY", 0, 90)], labeled: true)
    check(lcsv.hasPrefix("id,state,started,finished,seconds,commit,title,state_label,minutes\n") && lcsv.contains(",90,,," + PhoneProject.stateWord("READY") + ",1.5\n"), "csv: labeled state and minutes")
    check(HistoryFilter.csv([r("1", "READY", 0)]) == HistoryFilter.csv([r("1", "READY", 0)], labeled: false) && HistoryFilter.csv([r("1", "READY", 0)]).hasPrefix("id,state,started,finished,seconds,commit,title\n"), "csv: unlabeled as before")
    check(DeployStats.duration(91) == "1 min 31 s" && DeployStats.duration(120) == "2 min" && DeployStats.duration(59) == "59 s" && DeployStats.duration(600) == "10 min", "duration: minutes and seconds under 5 min")
    check(DeployStats.duration(5.4 * 3600, german: true) == "5,4 h" && DeployStats.duration(5.4 * 3600, german: false) == "5.4 h", "duration: decimal comma in German")

    // HistoryInsight
    let streak = [r("3", "READY", 200), r("2", "READY", 100), r("1", "READY", 0)]
    check(HistoryInsight.streakText(streak) == L("3 successful in a row", "3 erfolgreich in Folge"), "insight: short success streak text")
    check(HistoryInsight.weekdayName(4, german: true) == "Mittwoch" && HistoryInsight.weekdayName(1, german: false) == "Sunday" && HistoryInsight.weekdayName(8) == nil, "insight: weekday names")
    let titled = [r("dpl_a1", "READY", 0, title: "Fix the login form", sha: "abc1"), r("dpl_b2", "ERROR", 10, title: "Add cart", sha: "def2")]
    check(HistoryInsight.search(titled, "fix login").map(\.id) == ["dpl_a1"] && HistoryInsight.search(titled, "login cart").isEmpty, "insight: every word must be found")
    check(HistoryInsight.search(titled, "dpl_b").map(\.id) == ["dpl_b2"] && HistoryInsight.search(titled, PhoneProject.stateWord("ERROR")).map(\.id) == ["dpl_b2"], "insight: search by deploy id and state word")
    let groups = HistoryInsight.dayGroups([r("1", "READY", 0), r("2", "ERROR", 60), r("3", "READY", nil), r("4", "READY", 86_400 * 2)], calendar: utc)
    check(groups.count == 3 && groups.last?.day == nil && groups.last?.items.map(\.id) == ["3"] && groups[1].failed == 1 && groups[1].ok == 1 && groups[0].ok == 1,
          "insight: day groups with counts and an undated block")
    check(HistoryInsight.dayGroups([r("1", "READY", 0)], calendar: utc).count == 1 && HistoryInsight.undatedTitle == L("Unknown date", "Ohne Datum"), "insight: no undated block when all have a time")
    let hist = [r("3", "READY", 300), r("2", "ERROR", 200), r("1", "READY", 100, title: String(repeating: "x", count: 80))]
    let m0 = HistoryInsight.rollbackMessage(records: hist, target: hist[0], unlock: "Face ID", now: d0)
    let m1 = HistoryInsight.rollbackMessage(records: Array(hist.dropFirst()), target: hist[2], unlock: "Face ID", now: d0)
    let mn = HistoryInsight.rollbackMessage(records: hist, target: hist[2], unlock: "Face ID", now: d0.addingTimeInterval(40 * 86_400))
    check(m0 == L("This deploy goes live again. Asks for Face ID.", "Dieser Deploy geht wieder live. Fragt nach Face ID."), "rollback message: no newer deploys")
    check(m1.contains(L("1 newer deploy is then no longer live.", "1 neuerer Deploy ist dann nicht mehr live.")) && m1.contains("…") && !m1.contains(String(repeating: "x", count: 61)), "rollback message: one newer, long title shortened")
    check(mn.contains(L("2 newer deploys", "2 neuere Deploys")) && mn.contains(L("more than 30 days old", "über 30 Tage alt")), "rollback message: several newer, old target")
    check(HistoryInsight.logCounts(["Compiled, 0 errors", "no errors found", "import ErrorBoundary from './error-boundary.tsx'", "src/error.ts compiled"]) == (0, 0), "log counts: no false errors")
    check(HistoryInsight.logCounts(["npm ERR! code 1", "fatal: could not read", "TypeError: x is undefined", "Build error.", "0 warnings", "WARN deprecated"]) == (4, 1), "log counts: ERR!, fatal:, TypeError")
    check(HistoryInsight.logCountText((2, 1)) == L("2 error lines, 1 warning line", "2 Fehlerzeilen, 1 Warnzeile") && HistoryInsight.logCountText((1, 0)) == L("1 error line", "1 Fehlerzeile")
          && HistoryInsight.logCountText((0, 3)) == L("3 warning lines", "3 Warnzeilen") && HistoryInsight.logCountText((0, 0)) == nil, "log counts: text")
    let envs = [EnvName(name: "A", targets: [], changed: d0.addingTimeInterval(100)), EnvName(name: "B", targets: [], changed: d0.addingTimeInterval(-100)), EnvName(name: "C", targets: [], changed: nil)]
    check(HistoryInsight.envChangedSince(envs, d0) == ["A"], "insight: variables changed since a date")

    // DeployTimeline
    let src = [DeployTimeline.Source(key: "Vercel/a", name: "shop-web", records: [r("1", "READY", 0), r("2", "ERROR", 60), r("3", "CANCELED", 120)], provider: .vercel),
               DeployTimeline.Source(key: "Render/b", name: "api-core", records: [r("4", "live", 30)], provider: .render)]
    let now = d0.addingTimeInterval(3600)
    check(DeployTimeline.build(src, now: now, calendar: utc, failedOnly: true).flatMap(\.items).map(\.record.id) == ["2"], "timeline: failed only")
    check(DeployTimeline.build(src, now: now, calendar: utc, provider: .render).flatMap(\.items).map(\.record.id) == ["4"], "timeline: one provider")
    let pg = DeployTimeline.page(src, now: now, calendar: utc, limit: 2)
    check(pg.truncated && pg.days.flatMap(\.items).count == 2 && !DeployTimeline.page(src, now: now, calendar: utc).truncated
          && DeployTimeline.truncatedNote == L("Older deploys not shown", "Ältere Deploys nicht gezeigt"), "timeline: says when the limit cut deploys")
    let today = DeployTimeline.today(DeployTimeline.build(src, now: now, calendar: utc))
    check(today.live == 2 && today.failed == 1 && today.canceled == 1, "timeline: canceled counted today")

    // FailureHint
    check(FailureHint.hint(for: "npm ERR! code 1  eslint found 3 problems")?.en.contains("lint") == true && FailureHint.hint(for: "Lint failed")?.de.contains("Lint") == true, "hint: lint")
    check(FailureHint.hint(for: "error engine \"node\" is incompatible with this module")?.en.contains("Node version") == true && FailureHint.hint(for: "npm warn EBADENGINE Unsupported engine")?.anchor == nil, "hint: node version")
    check(FailureHint.hint(for: "==> No open ports detected, continuing to scan...")?.en.contains("PORT") == true, "hint: no open ports")
    check(FailureHint.hint(for: "fatal: Could not read from remote repository.")?.en.contains("Git connection") == true, "hint: git access")
    check(FailureHint.hint(for: "ReferenceError: window is not defined")?.en.contains("browser") == true && FailureHint.hint(for: "ReferenceError: window is not defined")?.action == nil
          && FailureHint.hint(for: "ReferenceError: foo is not defined") == nil && FailureHint.hint(for: "ReferenceError: API_URL is not defined")?.action == .envNames
          && FailureHint.hint(for: "Error: process.env.apiUrl is not defined")?.action == .envNames, "hint: only a setting's name points at the settings")
    check(FailureHint.hint(for: "Error: `API_URL` is not defined")?.action == .envNames, "hint: a setting's name in backticks")
    check(FailureHint.hint(for: "ERR_PNPM_OUTDATED_LOCKFILE Cannot install with \"frozen-lockfile\"")?.en.contains("lockfile") == true
          && FailureHint.hint(for: "npm ci can only install packages when your package.json and package-lock.json are in sync")?.en.contains("lockfile") == true, "hint: lockfile")
    check(FailureHint.hint(for: "==> Timed out waiting for the health check")?.en.contains("health check") == true && FailureHint.hint(for: "Health check passed") == nil, "hint: health check")
    check(FailureHint.hint(for: "src/a.ts(3,1): error TS2322: Type 'x'")?.en.contains("type error") == true && FailureHint.hint(for: "error tsconfig.json not found") == nil, "hint: TypeScript code only")
    check(FailureHint.hint(for: "heap out of memory")?.en.contains("NODE_OPTIONS=--max-old-space-size=4096") == true && FailureHint.hint(for: "ENOSPC")?.en.contains("without cache in the dashboard") == true
          && FailureHint.hint(for: "error TS2304")?.en.contains("tsc --noEmit") == true, "hint: concrete steps")
    check(FailureHint.hint(for: "env var API_URL is not set")?.action == .envNames && FailureHint.hint(for: "ENOSPC")?.action == .dashboard && FailureHint.hint(for: "command not found")?.action == nil, "hint: actions")
    check(FailureHint.hint(for: "several Vercel teams")?.en.hasPrefix("Several Vercel teams: choose one.") == true && FailureHint.topics.allSatisfy { t in FailureHint.hint(for: t.needle)?.anchor == t.anchor }, "hint: a sentence per topic")
    let lines = (1...40).map { $0 == 20 ? "Error: heap out of memory" : "line \($0)" }
    let shared = FailureHint.shareText(project: "shop-web", platform: "Vercel", lines: lines, errorAt: 19, german: true,
                                       at: utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: 5)), sha: "a1b2c3d4e5", timeZone: TimeZone(identifier: "UTC")!)
    check(shared.hasPrefix("shop-web (Vercel) · 2026-12-16 14:05 · a1b2c3d\nMögliche Ursache: ") && shared.contains("\n```\nline 17") && shared.hasSuffix("line 31\n```"), "share: time, commit, one term, code block")

    // EnvNames
    let v = EnvName.vercel(["envs": [
        ["key": "DB_URL", "value": "SECRET1", "target": ["production"], "type": "encrypted", "updatedAt": 1_700_000_000_000],
        ["key": "DB_URL", "value": "SECRET2", "target": ["preview"], "type": "sensitive", "updatedAt": 1_700_000_100_000],
        ["key": "FLAG", "target": ["preview"], "gitBranch": "feature-x", "type": "plain"],
        ["key": "DEV_ONLY", "target": ["development"]]]])
    check(v.map(\.name) == ["DB_URL", "DEV_ONLY", "FLAG"] && v[0].targets == ["preview", "production"] && v[0].changed == Date(timeIntervalSince1970: 1_700_000_100), "env names: one row per key, targets joined, newest change")
    check(v[0].kind == "sensitive" && v[0].kindLabel == L("sensitive", "sensibel") && v[2].kindLabel == nil && !String(describing: v).contains("SECRET"), "env names: kind kept, value never")
    check(v[2].targets == ["preview (feature-x)"] && EnvName.targetLabel("preview (feature-x)") == "Preview (feature-x)" && EnvName.targetLabel("production") == "Production", "env names: branch and labels")
    check(EnvName.differences(v).developmentOnly == ["DEV_ONLY"] && EnvName.differenceLines(v) == [L("Only in Development: ", "Nur in Development: ") + "DEV_ONLY"], "env names: development differences")
    check(EnvName.renderCursor((0..<100).map { ["cursor": "c\($0)", "envVar": ["key": "K\($0)"]] as JSON }, limit: 100) == "c99" && EnvName.renderCursor([["cursor": "c", "envVar": ["key": "K"]]], limit: 100) == nil, "env names: Render's next page")
    let sus = EnvName.suspicious([EnvName(name: "DATABASE_URL", targets: [], changed: nil), EnvName(name: "DATABSE_URL", targets: [], changed: nil), EnvName(name: "MY KEY", targets: [], changed: nil),
                                  EnvName(name: "Api_Url", targets: [], changed: nil), EnvName(name: "TOKEN_1", targets: [], changed: nil), EnvName(name: "TOKEN_2", targets: [], changed: nil)])
    check(sus.contains(.init(name: "DATABSE_URL", reason: .nearDuplicate(of: "DATABASE_URL"))) && sus.contains(.init(name: "MY KEY", reason: .space)) && sus.contains(.init(name: "Api_Url", reason: .mixedCase))
          && !sus.contains { $0.name.hasPrefix("TOKEN") } && sus.count == 3, "env names: suspicious names")
    check(EnvName.nearlyEqual("API_KEY", "APIK_EY") && !EnvName.nearlyEqual("API_KEY", "API_KEY") && !EnvName.nearlyEqual("SECRET", "SECURE"), "env names: one edit apart")

    // KeyHealth
    let suite = UserDefaults(suiteName: "ui74-detail-keyhealth")!
    let keep = KeyHealth.defaults
    KeyHealth.defaults = suite; KeyHealth.reset()
    let h = ["x-ratelimit-remaining": "4500", "x-ratelimit-limit": "5000", "x-ratelimit-reset": String(Int(d0.timeIntervalSince1970) + 700), "x-oauth-scopes": "repo, read:org"]
    KeyHealth.note(host: "api.github.com", headers: { h[$0] }, now: d0)
    KeyHealth.dropMemory()
    check(KeyHealth.limit(host: "api.github.com")?.remaining == 4500, "key health: limits come back after a start")
    check(KeyHealth.scopes(host: "api.github.com") == nil, "key health: scopes live in memory only")
    KeyHealth.note(host: "api.github.com", headers: { h[$0] }, now: d0)
    check(KeyHealth.scopes(host: "api.github.com") == ["repo", "read:org"], "key health: scope names noted")
    let lim = KeyHealth.Limit(remaining: 4500, limit: 5000, resetAt: d0.addingTimeInterval(700), seen: d0)
    check(KeyHealth.limitText(lim, now: d0) == L("4,500 of 5,000 left, resets in 12 min", "4.500 von 5.000 übrig, wieder voll in 12 Min."), "key health: limit text")
    check(KeyHealth.limitText(lim, now: d0.addingTimeInterval(800)) == L("4,500 of 5,000 left", "4.500 von 5.000 übrig"), "key health: no reset once past")
    KeyHealth.reset(); KeyHealth.defaults = keep; suite.removePersistentDomain(forName: "ui74-detail-keyhealth")
    check(KeyHealth.ageText(days: 0) == L("today", "heute") && KeyHealth.ageText(days: 1) == L("yesterday", "gestern") && KeyHealth.ageText(days: 95) == L("95 days ago", "vor 95 Tagen"), "key health: age text")
    check(KeyHealth.expiryText(.soon(days: 0)) == L("ends today", "endet heute") && KeyHealth.expiryText(.soon(days: 1)) == L("ends tomorrow", "endet morgen")
          && KeyHealth.expiryText(.ok(days: 40)) == L("ends in 40 days", "endet in 40 Tagen") && KeyHealth.expiryText(.over) == L("expired", "abgelaufen"), "key health: expiry text")

    // PhoneHealth
    check(PhoneHealth.sinceText(d0, now: d0.addingTimeInterval(3 * 3600 + 60)) == L("for 3 h", "seit 3 Std.") && PhoneHealth.sinceText(d0, now: d0.addingTimeInterval(2 * 86_400 + 5)) == L("for 2 days", "seit 2 Tagen")
          && PhoneHealth.sinceText(d0, now: d0.addingTimeInterval(20)) == L("for 1 min", "seit 1 Min."), "health: since text")
    let pa = PhoneProject(provider: .vercel, id: "a", name: "shop-web"), pb = PhoneProject(provider: .vercel, id: "b", name: "api-core")
    check(PhoneHealth.unread([pa, pb], history: { $0 == pa.key ? [r("1", "READY", 0)] : nil }) == 1, "health: projects without a history")
    check(PhoneHealth.unread([pa], history: { _ in [] }) == 0, "health: a read history without a finished deploy is not unread")

    // LogMask excerpt positions
    let log = (0..<200).map { $0 == 10 ? "Error: first" : $0 == 150 ? "Error: last" : "step \($0)" }
    let ex = LogMask.excerptDetail(log, before: 2, after: 3)
    check(ex.fullErrorAt == 10 && ex.errorAt == 2 && ex.fullLastErrorAt == 150 && ex.lines[ex.lastErrorAt ?? 0] == "Error: last" && ex.lines.contains("[…]"), "excerpt: first and last error")
    check(LogMask.excerptDetail(log, before: 2, after: 3).lines.prefix(6) == ArraySlice(LogMask.excerpt(log, before: 2, after: 3).lines), "excerpt: the first block as before")
    let one = LogMask.excerptDetail(["a", "Error: x", "b"])
    check(one.errorAt == 1 && one.lastErrorAt == 1 && one.lines == ["a", "Error: x", "b"] && LogMask.excerptDetail(["ok"]).fullErrorAt == nil, "excerpt: one error, none")

    // MARK: Rest of the cloud points (286): the age of a pull request
    let pullJSON = (try? JSONSerialization.jsonObject(with: Data(#"{"number":12,"title":"New header","user":{"login":"sam"},"html_url":"https://github.com/o/r/pull/12","head":{"sha":"abc"},"created_at":"2026-12-01T10:00:00Z","draft":true}"#.utf8))) as? JSON ?? [:]
    let pull = GitHub.pull(pullJSON)
    check(pull?.number == 12 && pull?.draft == true && pull?.createdAt == utc.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10)), "ui74 detail: pull request opened at")
    check(GitHub.pull(["number": 13])?.createdAt == nil && GitHub.pull(["title": "x"]) == nil, "ui74 detail: pull request without a date or a number")
}
