// IDEEN-23 control 9–12: folder and failures of `list --json`, the widget numbers, the history line, the quiet hours.
import Foundation

@MainActor func suite_round33_control() {
    func s(_ extra: String) -> ControlSession {
        let json = "{\"session\":\"a\",\"cwd\":\"/tmp/shop\",\"state\":\"working\",\"calls\":[],\"pending\":false,\"stuck\":false\(extra)}"
        return try! JSONDecoder().decode(ControlSession.self, from: Data(json.utf8))
    }
    expect("control: folder from list --json, else from cwd", [s("").folder, s(",\"folder\":\"web\"").folder], ["shop", "web"])
    expect("control: failed calls", [SessionControlText.failedText(s("")) ?? "nil", String(SessionControlText.failedText(s(",\"failures\":6"))?.prefix(2) ?? "")], ["nil", "6 "])
    let c = SessionControlText.widgetCounts([s(",\"waitingS\":5"), s(",\"waitingS\":5,\"askingS\":3,\"asking\":{\"kind\":\"permission\"}")])
    expect("control: widget numbers as `control count`", [c.stuck, c.asking, c.waiting], [0, 1, 1])
    expect("control: DEPLOYS_CONTROL_QUIET is read", [SessionControlText.parseQuiet("22-7")?.from ?? -1, SessionControlText.parseQuiet("7-7")?.from ?? -1,
                                                      SessionControlText.parseQuiet("x")?.from ?? -1], [22, -1, -1])
    // IDEEN-33 5–8, 10
    expect("33-5 failed>N", [SessionControlText.matches(s(",\"failures\":4"), "failed>3"), SessionControlText.matches(s(""), "failed>0")], [true, false])
    let rows = [ControlHistoryRow(folder: "a", sessions: 1, runS: 60, tools: 2, failures: 1), ControlHistoryRow(folder: "b", sessions: 2, runS: 30, tools: 3, failures: 0)]
    let t = SessionControlText.historyTotal(rows)
    expect("33-7 total", [t.sessions, Int(t.runS), Int(t.tools), Int(t.failures)], [3, 90, 5, 1])
    expect("33-7 markdown lines", SessionControlText.historyMarkdown(rows, demo: false).split(separator: "\n").count, 3)
    expect("33-6 args", SessionControlText.historyArgs(days: 7).suffix(2).joined(separator: " "), "--days 7")
    let d = UserDefaults(suiteName: testSuite("round33"))!
    d.removePersistentDomain(forName: testSuite("round33"))
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let night = Date(timeIntervalSince1970: 23 * 3600)
    expect("33-8 quiet", SessionControlText.quietNote(d, now: night, calendar: cal, env: ["DEPLOYS_CONTROL_QUIET": "22-7"])?.hasSuffix("07:00") == true, true)
    expect("33-8 not quiet", SessionControlText.quietNote(d, now: night, calendar: cal, env: [:]) ?? "nil", "nil")
    d.removePersistentDomain(forName: testSuite("round33"))
    expect("33-10 markdown", ShortcutCatalog.markdown([ShortcutGroup(name: "A", entries: [.init(keys: "⌘K", title: "x")])]), "## A\n\n- `⌘K` x")
}
