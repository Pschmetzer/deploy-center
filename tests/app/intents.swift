// The Shortcuts actions' texts (app/IntentText.swift): what waits, one project's state, refusals, finding by name.
import Foundation

@MainActor func suite_intents() {
    func named(_ n: String, _ p: Platform = .vercel) -> Item {
        var i = Item(id: n, name: n, detail: "", platform: p, deployable: true, auto: false, note: nil, link: nil)
        i.lastSha = "a"; i.headSha = "a"; i.changed = false; i.lastAt = Date(); i.lastState = "READY"
        return i
    }
    // Nothing waiting: one sentence, no list.
    expect("intents: nothing waits", IntentText.waiting([]), L("Everything merged is live.", "Alles Gemergte ist live."))
    // One and many; past five names "and N more".
    var w = item(changed: true, commits: 2); w.lastAt = Date()
    let one = IntentText.waiting([w])
    expect("intents: one waiting names it", one.contains("app") && one.contains("2"), true)
    expect("intents: one waiting is singular", one.hasPrefix(L("1 project waits", "1 Projekt wartet")), true)
    let seven = IntentText.waiting(Array(repeating: w, count: 7))
    expect("intents: seven waiting counts them", seven.hasPrefix(L("7 projects", "7 Projekte")), true)
    expect("intents: seven waiting says 2 more", seven.contains(L("and 2 more", "und 2 weitere")), true)

    // Status: live, waiting, failed, deploying, never deployed.
    let live = named("docs")
    expect("intents: live says nothing waits", IntentText.status(live).hasSuffix(L("live, nothing waiting.", "live, nichts wartet.")), true)
    expect("intents: status names the platform", IntentText.status(live).contains("Vercel"), true)
    expect("intents: waiting status", IntentText.status(w).contains(L("live, but ", "live, aber ")), true)
    var failed = failedItem(); failed.lastAt = Date()
    expect("intents: failed status", IntentText.status(failed).contains(L("failed", "fehlgeschlagen")), true)
    var running = named("api"); running.state = .running("building")
    expect("intents: deploying status", IntentText.status(running).contains(L("deploying now", "wird gerade deployt")), true)
    // A deploy that failed here counts before the platform's older fields; a failed first deploy is a failure.
    var failedHere = named("web"); failedHere.state = .failed("boom")
    expect("intents: failed here", IntentText.status(failedHere).contains(L("failed", "fehlgeschlagen")) && IntentText.status(failedHere).contains("boom"), true)
    var firstFailed = named("first"); firstFailed.lastAt = nil; firstFailed.lastSha = nil; firstFailed.lastState = nil; firstFailed.latestState = "ERROR"
    expect("intents: a failed first deploy is a failure", IntentText.status(firstFailed).contains(L("failed", "fehlgeschlagen")), true)
    var never = named("new"); never.lastAt = nil; never.lastSha = nil; never.changed = nil; never.headSha = nil
    expect("intents: never deployed", IntentText.status(never).contains(L("never deployed", "noch nie deployt")), true)

    // A deploy from Shortcuts: refused in observer mode, for a row that cannot deploy and for one under way.
    expect("intents: a normal row may ask", IntentText.deployRefusal(w, observer: false) == nil, true)
    expect("intents: observer refuses", IntentText.deployRefusal(w, observer: true) != nil, true)
    expect("intents: running refuses", IntentText.deployRefusal(running, observer: false) != nil, true)
    let fixed = Item(id: "x", name: "x", detail: "", platform: .render, deployable: false, auto: false, note: nil, link: nil)
    expect("intents: not deployable refuses", IntentText.deployRefusal(fixed, observer: false) != nil, true)
    expect("intents: the question names the project", IntentText.deployQuestion(w).contains("app"), true)
    expect("intents: the question says when nothing is new", IntentText.deployQuestion(live).contains(L("the same commit again", "derselbe Commit nochmal")), true)

    // Finding a project: case and accents ignored, the exact name first, hidden rows out, empty text lists all.
    let rows = [named("shop-admin"), named("Shop"), named("café"), named("docs", .render)]
    expect("intents: exact match first", IntentText.matching("shop", in: rows).map(\.name), ["Shop", "shop-admin"])
    expect("intents: accents ignored", IntentText.matching("cafe", in: rows).map(\.name), ["café"])
    expect("intents: hidden left out", IntentText.matching("shop", in: rows, hidden: { $0.name == "Shop" }).map(\.name), ["shop-admin"])
    // Demo mode: the stand-in name Shortcuts shows is what is searched.
    let demoWas = UserDefaults.standard.bool(forKey: "demoMode")
    UserDefaults.standard.set(true, forKey: "demoMode")
    let shown = Demo.mask("Shop")
    expect("intents: demo searches the shown name", IntentText.matching(shown, in: rows).map(\.name).first ?? "-", "Shop")
    UserDefaults.standard.set(demoWas, forKey: "demoMode")
    expect("intents: empty lists all, sorted", IntentText.matching("", in: rows).map(\.name), ["café", "docs", "Shop", "shop-admin"])

    expect("intents: one Codex finding is singular", IntentText.codexFindings(open: 1, high: 1),
           L("1 open finding, 1 high.", "1 offener Fund, davon 1 hoch."))
    expect("intents: several Codex findings", IntentText.codexFindings(open: 3, high: 1),
           L("3 open findings, 1 high.", "3 offene Funde, davon 1 hoch."))
}
