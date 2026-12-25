// Settings > Help > "Setting up" (SetupChecklist.swift): the answer of `deploys setup --json`, decoded with the app's model.
import Foundation

func suite_setup_checklist() {
    let json = #"{"done":1,"todo":2,"next":"tools","steps":[{"id":"tools","state":"todo","title":"Tools","says":"gh is not logged in","next":"gh auth login","detail":"gh-login"},{"id":"platform","state":"done","title":"A platform","says":"connected: Vercel","next":null,"detail":"Vercel"},{"id":"autodeploy","state":"todo","title":"Auto-deploy off","says":"2 project(s) still build on every push","next":"deploys vercel autodeploy-off --all","detail":"2"},{"id":"window","state":"optional","title":"A deploy window","says":"up to you","next":"deploys freeze add fri 15:00","detail":null},{"id":"later","state":"todo","title":"Something new","says":"a step this app does not know","next":null}]}"#
    guard let r = SetupReport.parse(Data(json.utf8)) else { expect("setup: decoded", false, true); return }
    expect("setup: steps", r.steps.map(\.id), ["tools", "platform", "autodeploy", "window", "later"])
    expect("setup: next", r.next ?? "", "tools")
    expect("setup: a step without detail decodes", r.steps.last?.detail == nil, true)
    expect("setup: says, gh login", SetupReport.says(r.steps[0]), L("gh is not logged in: without it nothing knows what waits", "gh ist nicht angemeldet: ohne das weiß nichts, was wartet"))
    expect("setup: says, connected", SetupReport.says(r.steps[1]), L("Connected: Vercel", "Verbunden: Vercel"))
    expect("setup: says, the count", SetupReport.says(r.steps[2]), L("2 project(s) still build on every push (each platform: deploys <platform> autodeploy-off --all)", "2 Projekt(e) bauen noch bei jedem Push (je Plattform: deploys <platform> autodeploy-off --all)"))
    expect("setup: an unknown step keeps the script's text", SetupReport.says(r.steps[4]), "a step this app does not know")
    expect("setup: title of an unknown step", SetupReport.title("later", fallback: "Something new"), "Something new")
    expect("setup: symbols", [SetupReport.symbol("done"), SetupReport.symbol("todo"), SetupReport.symbol("optional"), SetupReport.symbol("x")],
           ["checkmark.circle.fill", "xmark.circle", "circle.dashed", "questionmark.circle"])
    expect("setup: summary", r.summary, L("1 of 5 done, 2 to do.", "1 von 5 erledigt, 2 offen."))
}

func suite_setup_checklist_failure() {
    expect("setup: a missing jq is recognised", SetupReport.jqMissing("env: jq: No such file or directory"), true)
    expect("setup: another failure is not jq", SetupReport.jqMissing("timed out after 90 s"), false)
    expect("setup: the failure names the command", SetupReport.failureText("timed out").contains("deploys setup"), true)
}
