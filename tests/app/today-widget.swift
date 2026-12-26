// The "Today" widget's part of the snapshot: what it counts, what it leaves unknown, the day it belongs to.
import Foundation

func suite_today() {
    let dec = JSONDecoder()
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
    let noon = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 12))!
    let yesterday = noon.addingTimeInterval(-86_400)

    // Old snapshots (no "today") still decode; one with it survives a round trip; the gallery sample has one.
    let old = #"{"version":1,"at":"2026-11-28T10:00:00Z","demo":false,"waitingProjects":0,"waitingCommits":0,"waitingPRs":0,"building":0,"failed":0,"projects":[]}"#
    let oldSnap = try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: Data(old.utf8))
    expect("today: an old snapshot decodes", oldSnap != nil, true)
    expect("today: an old snapshot has no today", oldSnap?.today == nil, true)
    let sample = DeploySnapshot.sample
    expect("today: the sample has today", sample.today != nil, true)
    let data = (try? DeploySnapshot.encoder.encode(sample)) ?? Data()
    expect("today: round trip", (try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: data))?.today == sample.today, true)

    // sameContent ignores the time but sees a change of today's numbers (the old copy dropped new fields).
    var later = sample; later.at = sample.at.addingTimeInterval(60)
    expect("today: same content apart from the time", sample.sameContent(as: later), true)
    later.today?.mac = .init(level: "red", freeGB: 2)
    expect("today: a new Mac level is new content", sample.sameContent(as: later), false)

    // The journal of today: live, rollback and forced count as live; failed as failed; other days and previews not.
    func entry(_ at: Date, _ result: String) -> JournalEntry { JournalEntry(at: at, platform: "Vercel", name: "app", result: result, seconds: 30, detail: nil) }
    let journal = [entry(noon, "live"), entry(noon, "rollback"), entry(noon, "forced"), entry(noon, "failed"),
                   entry(noon, "preview"), entry(noon, "skipped"), entry(yesterday, "live"), entry(yesterday, "failed")]
    let d = TodaySummary.deploys(journal, now: noon, calendar: cal)
    expect("today: deploys live today", d.live, 3)
    expect("today: deploys failed today", d.failed, 1)
    let cleanup = JournalEntry(at: noon, platform: "cli", name: "disk", result: "live", seconds: nil, detail: nil)
    expect("today: a cleanup is no deploy", TodaySummary.deploys(journal + [cleanup], now: noon, calendar: cal).live, 3)
    let noisy = journal + [entry(noon, "failed"),
                           JournalEntry(at: noon, platform: "GitHub", name: "shop#4", result: "failed", seconds: 1, detail: nil),
                           JournalEntry(at: noon, platform: "Vercel", name: "web", result: "failed", seconds: 1, detail: "web is being started already")]
    expect("today: a second try, a PR merge and a refused double start are no further failed builds",
           TodaySummary.deploys(noisy, now: noon, calendar: cal).failed, 1)

    // The sources: desktop sessions (all accounts), cloud sessions, PRs, the load guard.
    let desktop = try! dec.decode(DesktopSessionsSnapshot.self, from: Data("""
    {"totals":{"accounts":2,"open":9,"done":3,"waiting":2,"running":4,"stopped":1,"accountsWithDone":1},
     "accounts":[{"id":"a1","label":"Work","active":true,"open":5,"done":2,"waiting":1,"running":2,"stopped":1,"sessions":[
        {"id":"s1","title":"Fix login","folder":"app","state":"waiting","idleHours":1,"prs":[],"stopReason":null,"stopKey":null,"stopNote":null,"openUrl":"claude://x"},
        {"id":"s2","title":"","folder":"site","state":"stopped","idleHours":1,"prs":[],"stopReason":"limit","stopKey":"k","stopNote":null,"openUrl":"claude://y"},
        {"id":"s3","title":"Busy","folder":"api","state":"running","idleHours":0,"prs":[],"stopReason":null,"stopKey":null,"stopNote":null,"openUrl":"claude://z"}]},
      {"id":"a2","label":"Home","active":false,"open":4,"done":1,"waiting":1,"running":2,"stopped":0,"sessions":[]}]}
    """.utf8))
    let cloud = try! dec.decode(SessionsReport.self, from: Data("""
    {"settings":{"prefix":"claude/","wait":30,"idle":45,"hours":24},"repos":["me/app"],"errors":[],
     "summary":{"merged":2,"mergedLastHour":1,"open":5,"waiting":1,"stuck":1,"closed":0},
     "sessions":[{"repo":"me/app","branch":"claude/x","state":"stuck","title":"Slow job","idleMinutes":50}]}
    """.utf8))
    let prs = try! dec.decode(PRsReport.self, from: Data("""
    {"summary":{"open":4,"conflicts":1,"mergedToday":7},"conflicts":[{"repo":"me/app","pr":42,"title":"New page","state":"conflict"}],"errors":[]}
    """.utf8))
    let failed = [DeploySnapshot.Project(name: "web", platform: "Render", status: .failed, commits: 1, prs: 0, since: nil, message: nil)]
    let mem = try! dec.decode(TodaySummary.Memory.self, from: Data(#"{"time":1,"memory":{"totalMB":49152,"freePct":43}}"#.utf8))
    expect("today: free memory in whole GB", mem.freeGB ?? -1, 21)

    let t = TodaySummary.make(now: noon, calendar: cal, desktop: desktop, cloud: cloud, prs: prs, level: "red", memory: mem,
                              journal: journal, failed: failed, demo: false, mask: { $0 })
    expect("today: the day is the start of today", t.day == cal.startOfDay(for: noon), true)
    expect("today: sessions summed over all accounts", [t.sessions?.running ?? -1, t.sessions?.waiting ?? -1, t.sessions?.done ?? -1, t.sessions?.stopped ?? -1], [4, 2, 3, 1])
    expect("today: cloud sessions", [t.sessions?.cloudOpen ?? -1, t.sessions?.cloudStuck ?? -1], [5, 1])
    expect("today: PRs merged today and in conflict", [t.prs?.mergedToday ?? -1, t.prs?.conflicts ?? -1], [7, 1])
    expect("today: the Mac", "\(t.mac?.level ?? "")/\(t.mac?.freeGB ?? -1)", "red/21")
    expect("today: attention, most urgent first", t.attention.map(\.kind.rawValue), ["failed", "mac", "conflict", "waiting", "stopped", "stuck"])
    expect("today: a session without a title shows its folder", t.attention.first { $0.kind == .stopped }?.title ?? "", "site")
    expect("today: a waiting row says how long, and the account when there are two",
           t.attention.first { $0.kind == .waiting }?.detail ?? "", "\(TodaySummary.age(hours: 1)) · Work")
    let twice = try! dec.decode(DesktopSessionsSnapshot.self, from: Data("""
    {"totals":{"accounts":1,"open":3,"done":0,"waiting":3,"running":0,"stopped":0,"accountsWithDone":0},
     "accounts":[{"id":"a1","label":"Work","active":true,"open":3,"done":0,"waiting":3,"running":0,"stopped":0,"sessions":[
        {"id":"s1","title":"Fix login","folder":"app","state":"waiting","idleHours":1,"prs":[],"stopReason":null,"stopKey":null,"stopNote":null,"openUrl":"claude://a"},
        {"id":"s2","title":"Fix login","folder":"app","state":"waiting","idleHours":50,"prs":[],"stopReason":null,"stopKey":null,"stopNote":null,"openUrl":"claude://b"},
        {"id":"s3","title":"Docs","folder":"site","state":"waiting","idleHours":0,"prs":[],"stopReason":null,"stopKey":null,"stopNote":null,"openUrl":"claude://c"}]}]}
    """.utf8))
    let bundled = TodaySummary.make(now: noon, calendar: cal, desktop: twice, cloud: nil, prs: nil, level: nil, memory: nil,
                                    journal: [], failed: [], demo: false, mask: { $0 }).attention
    expect("today: the same title is one row with its count", bundled.map(\.title), ["Fix login ×2", "Docs"])
    expect("today: the oldest age, no account name when there is only one", bundled.map(\.detail), [TodaySummary.age(hours: 50), TodaySummary.age(hours: 0)])
    expect("today: the conflict names repo and PR", t.attention.first { $0.kind == .conflict }?.title ?? "", "me/app#42")

    // Nothing known is not zero: switched-off sources stay nil; an unknown level is no Mac at all.
    let none = TodaySummary.make(now: noon, calendar: cal, desktop: nil, cloud: nil, prs: nil, level: "unknown", memory: nil,
                                 journal: [], failed: [], demo: false, mask: { $0 })
    expect("today: no sources, no sessions", none.sessions == nil, true)
    let cloudOnly = TodaySummary.make(now: noon, calendar: cal, desktop: nil, cloud: cloud, prs: nil, level: nil, memory: nil,
                                      journal: [], failed: [], demo: false, mask: { $0 })
    expect("today: only cloud known, desktop counts unknown (not 0)", cloudOnly.sessions?.running == nil && cloudOnly.sessions?.waiting == nil, true)
    expect("today: only cloud known, cloud counted", cloudOnly.sessions?.cloudOpen ?? -1, 5)
    expect("today: no sources, no PRs", none.prs == nil, true)
    expect("today: an unknown level is not shown", none.mac == nil, true)
    expect("today: an empty journal is zero deploys", "\(none.deploys?.live ?? -1)/\(none.deploys?.failed ?? -1)", "0/0")
    let broken = try! dec.decode(PRsReport.self, from: Data(#"{"summary":{"mergedToday":3},"errors":[{"error":"gh"}]}"#.utf8))
    expect("today: a PR report with errors is shown as partial", TodaySummary.make(now: noon, calendar: cal, desktop: nil, cloud: nil, prs: broken, level: nil,
                                                                         memory: nil, journal: [], failed: [], demo: false).prs?.partial ?? false, true)

    // Demo mode: account labels and PR titles do not leave.
    let demo = TodaySummary.make(now: noon, calendar: cal, desktop: desktop, cloud: nil, prs: prs, level: "green", memory: nil,
                                 journal: [], failed: [], demo: true, mask: { "X-" + $0 })
    expect("today: demo hides the account label", demo.attention.contains { $0.detail.contains("Work") }, false)
    expect("today: demo hides the PR title", demo.attention.contains { $0.detail.contains("New page") }, false)
    expect("today: demo masks the names", demo.attention.first { $0.kind == .waiting }?.title ?? "", "X-Fix login")

    // At most eight items; and the numbers end at midnight.
    let many = (0..<12).map { DeploySnapshot.Today.Item(kind: .waiting, title: "s\($0)", detail: "") }
    expect("today: at most eight items", DeploySnapshot.Today.sorted(many).count, 8)
    expect("today: the total before the cut", t.attentionTotal, 6)
    expect("today: today's numbers count today", t.current(at: noon, calendar: cal) != nil, true)
    expect("today: yesterday's numbers are unknown", t.current(at: noon.addingTimeInterval(86_400), calendar: cal) == nil, true)
    let midnight = WidgetRefresh.nextMidnight(after: noon, calendar: cal)
    expect("today: next midnight", midnight == cal.startOfDay(for: noon.addingTimeInterval(86_400)), true)
    expect("today: just before midnight", WidgetRefresh.nextMidnight(after: midnight.addingTimeInterval(-1), calendar: cal) == midnight, true)

    // The "Mac load" widget: disk, heat, heavy checks and a pause of the load brake.
    let perf = try! dec.decode(PerfStatus.self, from: Data("""
    {"time":1,"level":"yellow","reasons":[],"admit":true,"load":{"one":4.2,"cores":8,"perCore":0.53},
     "swap":{"usedMB":512,"freeMB":1536,"swapoutMBPerMin":0},"checks":{"running":2,"cap":3},"claudeSessions":1,"groups":[],
     "disk":{"freeGB":180.7}}
    """.utf8))
    let paused = noon.addingTimeInterval(1800)
    let extra = TodaySummary.macExtra(perf: perf, thermal: .serious, brakeFile: "\(Int(paused.timeIntervalSince1970))\n", now: noon)
    expect("mac load: disk in whole GB, rounded down", extra.diskFreeGB ?? -1, 180)
    expect("mac load: heat", extra.thermal ?? "", "serious")
    expect("mac load: heavy checks and their cap", [extra.checks ?? -1, extra.checksCap ?? -1], [2, 3])
    expect("mac load: the brake is paused until", extra.brakeUntil == paused, true)
    expect("mac load: a pause that is over is none", TodaySummary.brakeUntil("\(Int(noon.timeIntervalSince1970) - 60)", now: noon) == nil, true)
    expect("mac load: no file, no pause", TodaySummary.brakeUntil(nil, now: noon) == nil, true)
    expect("mac load: an unreadable file is no pause", TodaySummary.brakeUntil("soon", now: noon) == nil, true)
    expect("mac load: every thermal state has a name", [ProcessInfo.ThermalState.nominal, .fair, .serious, .critical].map(TodaySummary.thermalName),
           ["nominal", "fair", "serious", "critical"])
    let noPerf = TodaySummary.macExtra(perf: nil, thermal: .nominal, brakeFile: nil, now: noon)
    expect("mac load: without a reading disk and checks are unknown", noPerf.diskFreeGB == nil && noPerf.checks == nil, true)
    let withExtra = TodaySummary.make(now: noon, calendar: cal, desktop: nil, cloud: nil, prs: nil, level: "yellow", memory: mem,
                                      journal: [], failed: [], demo: false, extra: extra)
    expect("mac load: the snapshot carries it", "\(withExtra.mac?.diskFreeGB ?? -1)/\(withExtra.mac?.thermal ?? "")/\(withExtra.mac?.checks ?? -1)", "180/serious/2")
    expect("mac load: and the pause", withExtra.mac?.brakeUntil == paused, true)
    // An unknown level is no Mac at all, whatever else is known.
    expect("mac load: no level, no Mac", TodaySummary.make(now: noon, calendar: cal, desktop: nil, cloud: nil, prs: nil, level: nil, memory: mem,
                                                          journal: [], failed: [], demo: false, extra: extra).mac == nil, true)
    // An older snapshot's Mac (level and memory only) still decodes; the new fields survive a round trip.
    let oldMac = try? DeploySnapshot.decoder.decode(DeploySnapshot.Today.Mac.self, from: Data(#"{"level":"green","freeGB":12}"#.utf8))
    expect("mac load: an old Mac part decodes", oldMac?.diskFreeGB == nil && oldMac?.freeGB == 12, true)
    let macData = (try? DeploySnapshot.encoder.encode(withExtra.mac)) ?? Data()
    expect("mac load: round trip", (try? DeploySnapshot.decoder.decode(DeploySnapshot.Today.Mac.self, from: macData)) == withExtra.mac, true)

    // A session's row knows which session to open; a demo does not say.
    expect("today: a row knows its session", t.attention.filter { $0.kind == .waiting || $0.kind == .stopped || $0.kind == .stuck }.map { $0.ref ?? "-" },
           ["s1", "s2", "me/app#claude/x"])
    expect("today: no session ids in demo mode", demo.attention.contains { $0.ref != nil }, false)

    // A cloud session that waits is in the list, as the tile counts it; what the three rows hide is named.
    let waitingCloud = try! dec.decode(SessionsReport.self, from: Data("""
    {"settings":{"prefix":"claude/","wait":30,"idle":45,"hours":24},"repos":["me/app"],"errors":[],
     "summary":{"merged":0,"mergedLastHour":0,"open":1,"waiting":1,"stuck":0,"closed":0},
     "sessions":[{"repo":"me/app","branch":"claude/y","state":"waiting","title":"Review me","pr":7}]}
    """.utf8))
    let both = TodaySummary.make(now: noon, calendar: cal, desktop: desktop, cloud: waitingCloud, prs: prs, level: "red", memory: nil,
                                 journal: [], failed: failed, demo: false, mask: { $0 })
    expect("today: a waiting cloud session is listed", both.attention.filter { $0.kind == .waiting }.map(\.title), ["Fix login", "Review me"])
    expect("control room: the rest and the stopped ones in it", ControlRoomText.more(both) ?? "",
           L("and 3 more", "und 3 weitere") + L(" · +1 stopped", " · +1 stehen geblieben"))
    expect("control room: nothing hidden, no line", ControlRoomText.more(none) == nil, true)
    // The heading names what it is made of; sessions standing for over a week are counted apart.
    expect("control room: the heading's parts", ControlRoomText.parts(.init(failed: 1, stopped: 2, old: 3, conflicts: 2)).map(\.text),
           [L("1 build failed", "1 Build rot"), L("2 conflicts", "2 Konflikte"), L("2 sessions stopped", "2 Sitzungen stehen"), L("3 stopped over 7 days", "3 stehen seit über 7 Tagen")])
    expect("control room: nothing to look at, no parts", ControlRoomText.parts(.init()).isEmpty, true)
    let week = try! dec.decode(SessionsReport.self, from: Data("""
    {"settings":{"prefix":"claude/","wait":30,"idle":45,"hours":24},"repos":["me/app"],"errors":[],
     "summary":{"merged":0,"mergedLastHour":0,"open":0,"waiting":0,"stuck":2,"closed":0},
     "sessions":[{"repo":"me/app","branch":"claude/a","state":"stuck","idleMinutes":90},{"repo":"me/app","branch":"claude/b","state":"stuck","idleMinutes":20000}]}
    """.utf8))
    let aged = TodaySummary.make(now: noon, calendar: cal, desktop: nil, cloud: week, prs: nil, level: "green", memory: nil,
                                 journal: [], failed: [], demo: false, mask: { $0 })
    expect("today: old standing sessions are counted apart", [aged.counts?.stopped ?? -1, aged.counts?.old ?? -1], [1, 1])
    // Only the line that needs a look is orange: a conflict or a waiting session does not color the main figure.
    expect("control room: waiting sessions color the detail", ControlRoomText.see(both).alert == .detail, true)
    expect("control room: no failed deploy, no color", ControlRoomText.ship(changed: 19, deploys: nil).alert == nil, true)
    // Two sessions that name the same merged pull request count it once.
    let sameTwice = try! JSONDecoder().decode(DoneTodaySnapshot.self, from: Data("""
    {"since":0,"count":2,"sessions":[
     {"id":"a","time":1,"title":"A","folder":"app","summary":"","archived":false,"openUrl":"","prs":[{"state":"MERGED","number":7,"repo":"me/app"}]},
     {"id":"b","time":2,"title":"B","folder":"app","summary":"","archived":false,"openUrl":"","prs":[{"state":"MERGED","number":7,"repo":"me/app"},{"state":"MERGED","number":7,"repo":"me/web"},{"state":"OPEN","number":8,"repo":"me/app"}]}]}
    """.utf8))
    expect("done today: a pull request counts once", sameTwice.merged, 2)
    expect("done today: a list from another day is not shown", DoneTodayText.isToday(sameTwice, now: noon, calendar: cal), false)
    expect("control room: cloud only, running is not known", ControlRoomText.see(cloudOnly).value, "–")
    expect("control room: a conflict opens Speed Mode, a waiting session All Sessions", [ControlRoomText.window(.conflict), ControlRoomText.window(.waiting)].map { $0 ?? "-" }, ["speed", "hub"])
    expect("control room: a failed build opens no window but its log", ControlRoomText.window(.failed) == nil, true)
    let shop = item(), other = item(.render)
    let failedRow = DeploySnapshot.Today.Item(kind: .failed, title: Demo.mask("app"), detail: Platform.render.rawValue)
    expect("control room: the failed row finds its project on its host", ControlRoomText.failedItem(failedRow, in: [shop, other])?.platform.rawValue ?? "-", Platform.render.rawValue)
    expect("control room: a project that is gone finds nothing", ControlRoomText.failedItem(failedRow, in: [shop]) == nil, true)
    var busy = none
    busy.mac = .init(level: "yellow", freeGB: 44)
    expect("control room: a busy Mac names the cause", ControlRoomText.steer(busy, cause: "Chrome").detail, "Chrome")
    expect("control room: without one, the free memory", ControlRoomText.steer(busy).detail, L("44 GB memory free", "44 GB Speicher frei"))
    busy.mac = .init(level: "green", freeGB: 44)
    expect("control room: a quiet Mac names no cause", ControlRoomText.steer(busy, cause: "Chrome").detail, L("44 GB memory free", "44 GB Speicher frei"))
}

/// On its own and late in main.swift: spinning the run loop also runs what earlier suites left queued.
func suite_today_journal() {
    // The journal is read off the main thread: a call never waits for it, a later one has the entry.
    MainActor.assumeIsolated {
        let store = Store()
        Journal.append(JournalEntry(platform: "Vercel", name: "app", result: "live", seconds: 30, detail: nil))
        Journal.flush()
        let before = store.todayJournal().count
        let end = Date().addingTimeInterval(5)
        while store.todayJournal().count == before && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        expect("today: a new journal line arrives after the background read", store.todayJournal().count > before, true)
        expect("today: the journal counts as read", Store.journalRead, true)
    }
}
