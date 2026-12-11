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

    // 2: the running calls, one line each.
    do {
        let calls = #"[{"pid":9,"ageS":300,"procs":3,"command":"npm test"},{"pid":10,"ageS":40,"procs":1,"command":"sleep\n5"}]"#
        let s = controlSession(bash: "npm test", calls: calls)
        expect("18-2 call lines", SessionControlText.callLines(s).joined(separator: "|"),
               L("5 min · 3 processes · npm test|40 s · sleep 5", "5 min · 3 Prozesse · npm test|40 s · sleep 5"))
        expect("18-2 calls title", SessionControlText.callsTitle(2), L("2 calls running", "2 Aufrufe laufen"))
        expect("18-2 one call", SessionControlText.callsTitle(1), L("1 call running", "1 Aufruf läuft"))
    }

    // 4: message templates are requests, never an approval.
    do {
        let t = SessionControlText.templates
        expect("18-4 four templates", t.count, 4)
        expect("18-4 no template approves anything", t.contains { text in ["approve", "allow", "yes", "genehmig", "erlaub"].contains { word in text.lowercased().contains(word) } }, false)
    }

    // 5: "Only stuck".
    do {
        let all = [controlSession("a", stuck: true), controlSession("b")]
        expect("18-5 only stuck filters", SessionControlText.shown(all, onlyStuck: true).map(\.session), ["a"])
        expect("18-5 off shows all", SessionControlText.shown(all, onlyStuck: false).count, 2)
        expect("18-5 title counts", SessionControlText.onlyStuckTitle(1), L("Only stuck (1)", "Nur hängende (1)"))
    }

    // 6: a failed read keeps the last list, with its age.
    do {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        expect("18-6 note without an earlier list", SessionControlText.failedNote("timeout", loadedAt: nil, now: t0),
               L("Could not read the sessions: timeout", "Sitzungen nicht lesbar: timeout"))
        expect("18-6 note names the age", SessionControlText.failedNote("timeout", loadedAt: t0, now: t0.addingTimeInterval(180))
               .contains(StaleList.age(t0, now: t0.addingTimeInterval(180))), true)
    }

    // 7: the folder for the Finder.
    expect("18-7 folder of an existing path", SessionControlText.folderURL(controlSession(), exists: { _ in true })?.path ?? "nil", "/w/shop")
    expect("18-7 no folder when it is gone", SessionControlText.folderURL(controlSession(), exists: { _ in false }) == nil, true)

    // 8: how fresh the list is.
    do {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        expect("18-8 just now", SessionControlText.updatedText(t0, now: t0.addingTimeInterval(2)), L("updated just now", "gerade aktualisiert"))
        expect("18-8 seconds", SessionControlText.updatedText(t0, now: t0.addingTimeInterval(20)), L("updated 20 s ago", "aktualisiert vor 20 s"))
        expect("18-8 a clock that is off", SessionControlText.updatedText(t0, now: t0.addingTimeInterval(-30)), L("updated just now", "gerade aktualisiert"))
    }
}
