// App tests: round 18 (app), the Claude Code sessions window (docs/IDEEN-18-app.md). Called from tests/app/main.swift.

import AppKit

/// One session as `deploys control list --json` answers, with what a test changes.
func controlSession(_ id: String = "aaaa1111", state: String = "waiting", lastTool: String? = nil, bash: String? = nil,
                    idleS: Int? = 180, calls: String = "[]", stuck: Bool = false) -> ControlSession {
    let b = bash.map { #"{"command":"\#($0)","since":1}"# } ?? "null"
    let t = lastTool.map { "\"\($0)\"" } ?? "null"
    let i = idleS.map(String.init) ?? "null"
    let json = """
    {"session":"\(id)","cwd":"/w/shop","pid":1,"state":"\(state)","lastAt":1,"lastEvent":"Stop","lastTool":\(t),
     "bash":\(b),"alive":true,"calls":\(calls),"idleS":\(i),"bashS":\(bash == nil ? "null" : "60"),"pending":false,"reason":null,"stuck":\(stuck)}
    """
    return try! JSONDecoder().decode(ControlSession.self, from: Data(json.utf8))
}

@MainActor func suite_round18_sessions() {
    // 1: the last step while no call runs.
    expect("18-1 last step with the tool", SessionControlText.lastStep(controlSession(lastTool: "Edit")) ?? "nil",
           L("last step 3 min ago: Edit", "letzter Schritt vor 3 min: Edit"))
    expect("18-1 last step without a tool", SessionControlText.lastStep(controlSession()) ?? "nil", L("last step 3 min ago", "letzter Schritt vor 3 min"))
    expect("18-1 none while Bash runs", SessionControlText.lastStep(controlSession(bash: "npm test")) == nil, true)
    expect("18-1 none without a time", SessionControlText.lastStep(controlSession(idleS: nil)) == nil, true)

    // 3: "Ask to stop" asks first and says what the session is doing.
    do {
        let q = SessionControlText.stopQuestion(controlSession(bash: "npm test"))
        expect("18-3 stop question names the folder", q.title, L("Ask “shop” to stop?", "„shop“ stoppen lassen?"))
        expect("18-3 stop question says what runs", q.info.hasSuffix("Bash 60 s: npm test"), true)
        expect("18-3 stop question: the last step without a call",
               SessionControlText.stopQuestion(controlSession(lastTool: "Edit")).info.hasSuffix(L("last step 3 min ago: Edit", "letzter Schritt vor 3 min: Edit")), true)
    }
}
