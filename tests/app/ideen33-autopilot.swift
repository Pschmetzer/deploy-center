import Foundation

@MainActor func suite_ideen33_autopilot() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let speed = try! JSONDecoder().decode(SpeedStatus.self, from: Data(#"{"on":true,"active":false}"#.utf8))
    let prs = try! JSONDecoder().decode(PRsReport.self, from: Data(#"{"summary":{"open":4,"conflicts":1,"mergedToday":3},"claude":{"signedIn":true,"down":true,"limit":{"resetsAt":1700003600}}}"#.utf8))
    let a = AutopilotSummary.make(now: now, speed: speed, prs: prs, freeBytes: 12_500_000_000, fullInDays: 9)
    expect("i33 autopilot: numbers", [a.openPRs, a.conflicts, a.mergedToday, a.diskFreeGB, a.diskFullInDays].compactMap { $0 }, [4, 1, 3, 12, 9])
    expect("i33 autopilot: speed and limit", a.speedOn == true && a.claudeLimited == true && a.claudeResetsAt == Date(timeIntervalSince1970: 1_700_003_600), true)
    let none = AutopilotSummary.make(now: now, speed: nil, prs: nil, freeBytes: nil, fullInDays: nil)
    expect("i33 autopilot: unknown is nil", none.speedOn == nil && none.openPRs == nil && none.claudeLimited == nil, true)
    expect("i33 autopilot: another day", a.mergedToday(at: now.addingTimeInterval(2 * 86400)) == nil, true)
    let d = UserDefaults(suiteName: testSuite("i33-autopilot"))!
    d.removePersistentDomain(forName: testSuite("i33-autopilot"))
    expect("i33 trend: one value is no line", AutopilotSummary.trend(open: 5, now: now, defaults: d) == nil, true)
    _ = AutopilotSummary.trend(open: 6, now: now, defaults: d)
    expect("i33 trend: one value an hour", AutopilotSummary.trend(open: 2, now: now.addingTimeInterval(3600), defaults: d) ?? [], [6, 2])
    expect("i33 phone: not twice within ten minutes", AutopilotPhone.due(a, sent: none, at: now, now: now.addingTimeInterval(60)), false)
    expect("i33 phone: a change goes out later", AutopilotPhone.due(a, sent: none, at: now, now: now.addingTimeInterval(700)), true)
    expect("i33 phone: unchanged waits an hour", [AutopilotPhone.due(a, sent: a, at: now, now: now.addingTimeInterval(700)), AutopilotPhone.due(a, sent: a, at: now, now: now.addingTimeInterval(3700))], [false, true])
    // How busy the Mac is goes along: only from a fresh reading, and a new level is news.
    func perf(_ level: String) -> PerfStatus { try! JSONDecoder().decode(PerfStatus.self, from: Data("{\"time\":1700000000,\"level\":\"\(level)\"}".utf8)) }
    expect("phone mac: level and waiting checks", AutopilotPhone.mac(perf("red"), waiting: 4, now: now) == .init(level: "red", waitingChecks: 4), true)
    expect("phone mac: an old reading is none", AutopilotPhone.mac(perf("red"), waiting: 4, now: now.addingTimeInterval(600)) == nil, true)
    expect("phone mac: no reading and no level are none", AutopilotPhone.mac(nil, waiting: 0, now: now) == nil && AutopilotPhone.mac(perf("odd"), waiting: 0, now: now) == nil, true)
    var busy = a; busy.mac = .init(level: "red", waitingChecks: 4)
    expect("phone mac: a new level goes out", AutopilotPhone.due(busy, sent: a, at: now, now: now.addingTimeInterval(700)), true)
    var snap = DeploySnapshot.sample
    snap.autopilot = nil
    let old = try! DeploySnapshot.decoder.decode(DeploySnapshot.self, from: try! DeploySnapshot.encoder.encode(snap))
    expect("i33 snapshot without autopilot decodes", old.autopilot == nil, true)
}
