// The "nothing connected" state, setup wording, search typos and quotes, key helpers, tips (app/SetupState.swift and friends).
import Foundation

@MainActor
func suite_ui_setup() {
    func doctor(_ json: String) -> Doctor? { try? JSONDecoder().decode(Doctor.self, from: Data(json.utf8)) }
    let none = doctor(#"{"jq":true,"vercelCli":true,"vercelApi":true,"vercelLoggedIn":false,"renderKey":false}"#)
    let vercelOnly = doctor(#"{"jq":true,"vercelCli":true,"vercelApi":true,"vercelLoggedIn":true,"renderKey":false}"#)
    let noJq = doctor(#"{"jq":false}"#)
    let both: [Platform] = [.vercel, .render]

    expect("connection: nothing connected", Connection.nothingConnected(none, both), true)
    expect("connection: one connected is not nothing", Connection.nothingConnected(vercelOnly, both), false)
    expect("connection: no doctor yet flags nothing", Connection.nothingConnected(nil, both), false)
    expect("connection: jq missing is another screen", Connection.nothingConnected(noJq, both), false)
    expect("connection: no platform on", Connection.nothingConnected(none, []), false)
    expect("connection: count", Connection.connectedCount(vercelOnly, both), 1)
    expect("connection: old Vercel CLI is not connected", Connection.isConnected(.vercel, doctor(#"{"jq":true,"vercelCli":true,"vercelApi":false,"vercelLoggedIn":true}"#)), false)
    expect("connection: tab shows a dash, not 0", Connection.tabCount(.render, vercelOnly, count: "0"), "– ⚠︎")
    expect("connection: tab keeps its count when connected", Connection.tabCount(.vercel, vercelOnly, count: "3"), "3")
    expect("connection: spoken", Connection.tabSpoken(.render, vercelOnly, connected: "x").contains(L("not connected", "nicht verbunden")), true)
    expect("connection: 401 asks to reconnect", Connection.needsReconnect("HTTP 401 unauthorized"), true)
    expect("connection: 4013 does not", Connection.needsReconnect("project 4013 failed"), false)
    expect("connection: footer hint", Connection.footerHint.isEmpty, false)

    expect("key problem: wrong", KeyProblem.classify("401 Unauthorized"), KeyProblem.wrong)
    expect("key problem: offline", KeyProblem.classify("Could not resolve host: api.render.com"), KeyProblem.offline)
    expect("key problem: keychain", KeyProblem.classify("User interaction is not allowed (keychain)"), KeyProblem.keychainLocked)
    expect("key problem: other", KeyProblem.classify("boom"), KeyProblem.other)
    expect("slow check: 14 s is not slow", SlowCheck.isSlow(since: Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 14)), false)
    expect("slow check: 15 s is", SlowCheck.isSlow(since: Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 15)), true)

    // Terminal: only the listed commands.
    expect("terminal: free text is refused", TerminalRun.open("rm -rf /"), false)
    expect("terminal: allowed list", TerminalRun.allowed.contains("vercel login"), true)

    // Without gh nothing on GitHub counts as waiting, so "everything is live" must not be said.
    let noGh = doctor(#"{"jq":true,"githubCli":false,"githubLoggedIn":false,"gitlabCli":false,"gitlabLoggedIn":false}"#)
    let glabOnly = doctor(#"{"jq":true,"githubCli":false,"gitlabCli":true,"gitlabLoggedIn":true}"#)
    let withGh = doctor(#"{"jq":true,"githubCli":true,"githubLoggedIn":true}"#)
    expect("gh missing: said instead of all live", MainTexts.liveCaveat(providers: ProviderInfo.builtIn, doctor: noGh) ?? "",
           L("Waiting changes are not counted: GitHub CLI is missing", "Wartendes wird nicht gezählt: GitHub CLI fehlt"))
    expect("gh missing: GitLab repos are read with glab", MainTexts.ghMissing(glabOnly, repos: ["gitlab.com/acme/shop", nil]), false)
    expect("gh missing: a GitHub repo among them is not", MainTexts.ghMissing(glabOnly, repos: ["gitlab.com/acme/shop", "acme/site"]), true)
    expect("gh missing: not with gh, nor before the doctor answers", MainTexts.ghMissing(withGh, repos: []) || MainTexts.ghMissing(nil, repos: []), false)
    expect("terminal: gh can be installed", TerminalRun.allowed.contains("brew install gh"), true)

    // The Vercel CLI comes with npm: without it, Node.js goes first.
    let bare = VercelSteps(cli: false, npm: false, brew: true)
    expect("vercel setup: Node.js first without npm", bare.commands, ["brew install node", "npm i -g vercel", "vercel login"])
    expect("vercel setup: every step can run in Terminal", bare.commands.allSatisfy { TerminalRun.allowed.contains($0) }, true)
    expect("vercel setup: brew.sh only without Homebrew", bare.link == nil && VercelSteps(cli: false, npm: false, brew: false).link != nil, true)
    expect("vercel setup: npm is there", VercelSteps(cli: false, npm: true, brew: false).commands, ["npm i -g vercel", "vercel login"])
    expect("vercel setup: the CLI is there", VercelSteps(cli: true, npm: false, brew: false).commands, ["vercel login"])
    expect("doctor: npm read, unknown with an older script", "\(doctor(#"{"npm":false}"#)?.npm == false) \(doctor(#"{"jq":true}"#)?.npm == nil)", "true true")

    // First start also without anything to turn off, once nothing is connected.
    expect("first start: nothing connected", "\(FirstStart.due(done: false, autoOn: 0, nothingConnected: true)) \(FirstStart.due(done: true, autoOn: 0, nothingConnected: true))", "true false")

    // The glossary's "?": every term has an entry in both glossaries, and the row knows which word it shows.
    for (lang, file) in [("en", "docs/GLOSSARY.md"), ("de", "docs/GLOSSARY.de.md")] {
        let doc = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        expect("glossary: every term is in \(file)", GlossaryTerm.allCases.filter { !doc.contains("\n## " + (lang == "en" ? $0.heading.en : $0.heading.de) + "\n") }.map(\.rawValue), [String]())
    }
    expect("glossary: one sentence each", GlossaryTerm.allCases.allSatisfy { t in [true, false].allSatisfy { t.text(german: $0).hasSuffix(".") && !t.text(german: $0).dropLast().contains(". ") } }, true)
    expect("row words: preview, rollback, ignore command, none", [
        RowHints.terms(state: .done(nil), preview: true, rolledBack: false), RowHints.terms(state: .done(nil), preview: false, rolledBack: true),
        RowHints.terms(state: .skipped("Skipped or canceled by Vercel (Ignored Build Step?)"), preview: false, rolledBack: false),
        RowHints.terms(state: .done(nil), preview: false, rolledBack: false)].map { $0.map(\.rawValue) },
        [["preview"], ["rollback"], ["ignoreCommand"], [String]()])
    // The first start's two questions: prefilled from what was found, and three steps from the answers.
    expect("first start: found hosts and the extra ones are ticked", FirstStartPlan.prefill(found: ["vercel"], enabled: ["vercel", "render", "netlify"]).sorted(), ["netlify", "vercel"])
    expect("first start: nothing found keeps what is on", FirstStartPlan.prefill(found: [], enabled: ["vercel", "render"]).sorted(), ["render", "vercel"])
    expect("first start: only differences are switched", FirstStartPlan.changes(all: [(id: "vercel", on: true), (id: "render", on: true), (id: "netlify", on: false)], picked: ["vercel", "netlify"]).map { "\($0.id)=\($0.on)" }, ["render=false", "netlify=true"])
    let withClaude = FirstStartPlan.steps(hosts: [(label: "Vercel", connected: true)], autoOn: 0, claude: true, autofixOn: false, guardOn: true)
    expect("first start: three steps with Claude", withClaude.map { "\($0.id) \($0.done)" }, ["connect true", "autodeploy true", "autofix false"])
    let noClaude = FirstStartPlan.steps(hosts: [(label: "Vercel", connected: true), (label: "Render", connected: false)], autoOn: nil, claude: false, autofixOn: true, guardOn: true)
    expect("first start: without Claude the guard, unknown is not done", noClaude.map { "\($0.id) \($0.done)" }, ["connect false", "autodeploy false", "guard true"])
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("dc-home-\(UUID().uuidString)")
    let before = FirstStartPlan.claudeFound(home: home)
    try? FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    expect("first start: the .claude folder is found", "\(before) \(FirstStartPlan.claudeFound(home: home))", "false true")
    try? FileManager.default.removeItem(at: home)
    expect("doctor: providers with a working key", doctor(#"{"providers":{"netlify":{"keyOk":true},"fly":{"keyOk":false}}}"#)?.keysOk.sorted() ?? [], ["netlify"])

    // The first start's button per platform opens that platform, not always the first one.
    expect("setup target: the asked platform", Connection.setupTarget("connect-render", both, none)?.cli ?? "-", "render")
    expect("setup target: else the first not connected", Connection.setupTarget("connect", both, vercelOnly)?.cli ?? "-", "render")
    expect("setup target: all connected", Connection.setupTarget("connect", [.vercel], vercelOnly)?.cli ?? "-", "-")

    // Search: quotes, typos.
    let q = SearchQuery(#""my app" is:failed host:render"#)
    expect("search: phrase with a space", q.text, "my app")
    expect("search: operators beside a phrase", "\(q.failed) \(q.platform ?? "-")", "true render")
    expect("search: a quoted operator is text", SearchQuery(#""is:failed""#).text, "is:failed")
    expect("search: open quote runs to the end", SearchQuery(#""my app"#).text, "my app")
    expect("search: typo suggestion", SearchQuery("is:faild").typo?.suggestion ?? "-", "is:failed")
    expect("search: host typo", SearchQuery("host:rendr api").typo?.suggestion ?? "-", "host:render")
    expect("search: a plain word is no typo", SearchQuery("api").typo == nil, true)
    expect("search: a right operator is no typo", SearchQuery("is:failed").typo == nil, true)
    expect("search: far from any operator", SearchQuery("foo:bar").typo == nil, true)
    expect("search: toggledFailed still works", SearchQuery.toggledFailed("api"), "api is:failed")

    // Tips: each has text; clickable ones name an action; all English/German pairs exist (check-strings.py).
    expect("tips: all non-empty", Tips.entries.allSatisfy { !$0.text.isEmpty }, true)
    expect("tips: some can be clicked", Tips.entries.contains { $0.action != nil }, true)
    expect("tips: `all` is the texts", Tips.all, Tips.entries.map(\.text))
    expect("tips: operators, shift range, ⌘/, saved searches are mentioned",
           ["is:failed", "⇧", "⌘/", "Save"].allSatisfy { w in Tips.all.contains { $0.contains(w) || $0.contains("Speichern") || $0.contains("speichern") } }, true)

    // Row keys.
    let run = failedItem()
    expect("keys: retry a failed row", ListKeys.canRetry(run, observer: false), true)
    expect("keys: no retry in observer mode", ListKeys.canRetry(run, observer: true), false)
    expect("keys: deploy needs no running deploy", ListKeys.canDeploy(item(changed: true), observer: false), true)
    expect("keys: shortcut catalog lists the new keys", ShortcutCatalog.groups.flatMap(\.entries).map(\.keys).contains("⌥⌘↩"), true)

    // The wording: one phrase for going live.
    expect("wording: go live", Wording.goLive, L("Go live", "Live schalten"))
    let sources = (try? FileManager.default.contentsOfDirectory(atPath: "app"))?.filter { $0.hasSuffix(".swift") } ?? []
    var banned: [String] = []
    for f in sources {
        let text = (try? String(contentsOfFile: "app/\(f)", encoding: .utf8)) ?? ""
        for w in ["\"Live deployen", "\"Deploy live\"", "live deployen\""] where text.contains(w) { banned.append("\(f): \(w)") }
    }
    expect("wording: no second phrase for going live", banned, [] as [String])

    // The hover read leaves GitHub alone when its budget is low.
    expect("hover: budget floor", WaitingHover.budgetFloor, 500)

    expect("address: a query may hold a key", Store.shownAddress("https://shop.example/health?token=abc"), "https://shop.example/health?…")
    expect("address: without a query unchanged", Store.shownAddress("https://shop.example/health"), "https://shop.example/health")
    let errors = [NSRange(location: 5, length: 3), NSRange(location: 20, length: 3)]
    expect("log rotor: first", LogErrorRotor.next(after: nil, forward: true, in: errors)?.location ?? -1, 5)
    expect("log rotor: next", LogErrorRotor.next(after: 5, forward: true, in: errors)?.location ?? -1, 20)
    expect("log rotor: back", LogErrorRotor.next(after: 20, forward: false, in: errors)?.location ?? -1, 5)
    expect("log rotor: nothing after the last", LogErrorRotor.next(after: 20, forward: true, in: errors) == nil, true)
}
