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
}
