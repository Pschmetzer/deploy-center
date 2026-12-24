// Test accounts (TestLogins.swift): the list from `deploys logins test list --json`, the states in words, and the calls the
// section makes: a changed command is shown and confirmed with its hash before anything runs; no yes, no run. Fake runner, no keychain.
import Foundation

private final class Calls: @unchecked Sendable {
    private let lock = NSLock(); private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list.map { $0.joined(separator: " ") } }
}

func suite_test_logins() {
    let hub = LoginEntry.parse(Data(#"[{"id":"vercel:shop","label":"shop","kind":"app","state":"missing"},{"id":"vercel:site","label":"site","kind":"app","state":"missing"},{"id":"own","label":"own","kind":"app","state":"missing"}]"#.utf8)) ?? []
    let listed = TestAccount.parse(Data(#"[{"project":"shop","state":"no-description"},{"project":"Site","state":"no-login"},{"project":"own","state":"no-login"}]"#.utf8)) ?? []
    expect("overview: only an app whose code has no sign-in is left out", TestAccount.withoutLogin(hub, listed), ["vercel:site"])
    let have = TestAccount.parse(Data(#"[{"project":"Shop","state":"shared"},{"project":"site","state":"ready"},{"project":"own","state":"ready"}]"#.utf8)) ?? []
    expect("overview: apps with a test account, their own or a shared one", TestAccount.withAccount(hub, have).sorted(), ["vercel:shop", "vercel:site"])
    expect("test logins: a shared account counts as done and cannot be removed", "\(TestAccount.counts(have)) \(have[0].exists) \(have[0].canCreate)", "(ready: 3, open: 0, none: 0) false false")
    func row(_ id: String, _ host: String, _ state: String, tested: Bool = false) -> LoginsOverview.Row {
        LoginsOverview.Row(ids: [id], label: id, url: URL(string: "https://" + host)!, host: host, state: state, stored: false, tested: tested)
    }
    expect("overview: only a signed-out app without a test account needs a sign-in",
           [row("a", "a.de", "missing"), row("b", "b.de", "expired", tested: true), row("c", "c.de", "connected")].map(\.needsSignIn), [true, false, false])
    let one = LoginsOverview.Row.merged([row("s1", "s.de", "missing"), row("x", "x.de", "missing"), row("S1", "s.de", "missing"), row("s2", "s.de", "missing")])
    expect("overview: one row per site", one.map { "\($0.label)|\($0.ids.count)" }, ["s1, s2|3", "x|1"])

    let json = #"[{"project":"shop","user":"dctest-shop","url":"http://localhost:3000","state":"ready","created":1790000000},{"project":"api","user":null,"url":null,"state":"no-description","created":null},{"project":"web","user":"dctest-web","url":"http://localhost:3001","state":"changed","created":null}]"#
    let rows = TestAccount.parse(Data(json.utf8)) ?? []
    expect("test logins: rows read", rows.map(\.project), ["shop", "api", "web"])
    expect("test logins: junk is nil", TestAccount.parse(Data("nope".utf8)) == nil, true)
    expect("test logins: a ready account can be removed, not made", "\(rows[0].exists) \(rows[0].canCreate)", "true false")
    expect("test logins: a changed command needs a yes", "\(rows[2].needsConfirm) \(rows[2].canCreate)", "true true")
    expect("test logins: no description cannot be made", rows[1].canCreate, false)
    expect("test logins: nothing yet only without descriptions", "\(TestAccount.nothingYet([rows[1]])) \(TestAccount.nothingYet(rows)) \(TestAccount.nothingYet([]))", "true false true")
    for s in ["ready", "shared", "missing", "needs-approval", "changed", "no-description", "no-login", "address-refused", "lost"] {
        let t = TestAccount(project: "p", user: nil, url: nil, state: s, created: nil).stateText
        expect("test logins: state \(s) has words", !t.isEmpty && (t != s || s == "ready"), true)
    }
    let none = TestAccount(project: "site", user: nil, url: nil, state: "no-login", created: nil)
    expect("test logins: no sign-in is neither open nor makeable", "\(none.canCreate) \(none.exists) \(none.canSuggest)", "false false false")
    expect("test logins: counts done, open, without sign-in", "\(TestAccount.counts(rows + [none]))", "(ready: 1, open: 2, none: 1)")
    expect("test logins: the summary line", TestAccount.summary(rows + [none]), L("1 done · 2 open · 1 without sign-in", "1 fertig · 2 offen · 1 ohne Anmeldung"))
    expect("test logins: only a missing description gets a suggestion button", rows.map(\.canSuggest), [false, true, false])
    let sug = TestAccountSuggestion.parse(Data(#"{"kind":"command","framework":"django","command":"python manage.py shell -c x","url":"http://localhost:8000","signals":[],"notes":["n"]}"#.utf8))
    expect("test logins: a command suggestion can be written", sug?.canWrite ?? false, true)
    expect("test logins: the suggestion text shows the command", sug?.text.contains("python manage.py shell -c x") ?? false, true)
    expect("test logins: a hint cannot be written", TestAccountSuggestion.parse(Data(#"{"kind":"hint","framework":null,"command":null,"url":null,"signals":[],"notes":["add a seed"]}"#.utf8))?.canWrite ?? true, false)
    expect("test logins: no sign-in is said honestly", TestAccountSuggestion.parse(Data(#"{"kind":"no-login","signals":[],"notes":[]}"#.utf8))?.text.contains(L("plain website", "reine Website")) ?? false, true)
    let plan = TestAccountPlan.parse(Data(#"{"command":"npm run seed","url":"http://localhost:3000","user":"dctest-web","dir":"/x/web","hash":"abc"}"#.utf8))
    expect("test logins: the question shows command, address and user", ["npm run seed", "http://localhost:3000", "dctest-web", "/x/web"].allSatisfy { plan?.question.contains($0) == true }, true)

    // A report card that failed keeps the script's own words.
    Tool.testRunner = { _ in throw ToolError(message: "gh is not logged in") }
    expect("card failure: the reason of a failed run", waitFor { await Tool.answer(["vulns", "--json"]) }.why, "gh is not logged in")
    Tool.testRunner = { _ in Data(#"{"error":"jq is missing"}"#.utf8) }
    expect("card failure: the reason the script printed", waitFor { await Tool.answer(["vulns", "--json"]) }.why, "jq is missing")
    expect("card failure: the test account list keeps it too", waitFor { await TestAccountsFlow.list() }.why, "jq is missing")
    Tool.testRunner = nil

    // The calls. A fake runner answers; every call is kept.
    let calls = Calls()
    Tool.testRunner = { args in
        calls.add(args)
        if args.starts(with: ["logins", "test", "show"]) { return Data(#"{"command":"npm run seed","url":"http://localhost:3001","user":"dctest-web","dir":"/x/web","hash":"h1"}"#.utf8) }
        if args.starts(with: ["logins", "test", "create"]) { return Data("web: test account dctest-web made.\n".utf8) }
        return Data("Confirmed.\n".utf8)
    }
    let no = waitFor { await TestAccountsFlow.create(rows[2]) { _ in false } }
    expect("test logins: not confirmed, nothing runs", calls.all.contains { $0.contains("approve") || $0.contains("create") }, false)
    expect("test logins: not confirmed says so", no.isEmpty, false)
    let shown = Box<TestAccountPlan>()
    let yes = waitFor { await TestAccountsFlow.create(rows[2]) { p in shown.value = p; return true } }
    expect("test logins: the person saw the command", shown.value?.command ?? "nil", "npm run seed")
    expect("test logins: confirm carries the hash it showed", calls.all.contains("logins test approve web --yes --hash h1"), true)
    expect("test logins: create comes after the confirmation", calls.all.suffix(2).joined(separator: "|"), "logins test approve web --yes --hash h1|logins test create web")
    expect("test logins: the result line is shown", yes, "web: test account dctest-web made.")
    let made = TestAccount(project: "api", user: "dctest-api", url: "http://localhost:3002", state: "missing", created: nil)
    let before = calls.all.count
    _ = waitFor { await TestAccountsFlow.create(made) { _ in false } }
    expect("test logins: an approved command is not asked again", calls.all.dropFirst(before).joined(separator: "|"), "logins test create api")
    Tool.testRunner = { _ in throw ToolError(message: "the command failed (exit 3)") }
    expect("test logins: a failure is told as it is", waitFor { await TestAccountsFlow.create(made) { _ in true } }, "the command failed (exit 3)")
    Tool.testRunner = nil

    // Create all missing: suggestions are shown and written, each command is confirmed, the rest is named with its reason.
    func open(_ p: String) -> TestAccount { TestAccount(project: p, user: nil, url: nil, state: "no-description", created: nil) }
    let all = Calls()
    Tool.testRunner = { args in
        all.add(args)
        if args.contains("suggest") { return Data(#"[{"project":"web","kind":"command","command":"npm run seed","url":"http://localhost:3001"},{"project":"blog","kind":"hint"},{"project":"far","kind":"no-checkout"}]"#.utf8) }
        if args.contains("show") { return Data(#"{"command":"npm run seed","url":"http://localhost:3001","user":"dctest-web","dir":"/x/web","hash":"h1"}"#.utf8) }
        return Data("made\n".utf8)
    }
    let every = [made, open("web"), open("blog"), open("far"), none]
    let report = waitFor { await TestAccountsFlow.createMissing(every, accept: { _, _ in true }, confirm: { _ in true }) }
    expect("test logins: create all makes, suggests, writes, confirms, makes", all.all.joined(separator: "|"),
           "logins test create api|logins test suggest --all --json|logins test init web|logins test show web --json|logins test approve web --yes --hash h1|logins test create web")
    expect("test logins: create all names what cannot be made", report.split(separator: "\n").suffix(2).map { String($0.split(separator: " ").last ?? "") }, ["blog", "far"])
    let mark = all.all.count
    _ = waitFor { await TestAccountsFlow.createMissing([open("web")], accept: { _, _ in false }, confirm: { _ in true }) }
    _ = waitFor { await TestAccountsFlow.createMissing([open("web")], accept: { _, _ in true }, confirm: { _ in false }) }
    expect("test logins: create all runs nothing without both yeses", all.all.dropFirst(mark).contains { $0.contains("approve") || $0.contains("create") }, false)
    Tool.testRunner = nil

    // The connection to the automatic sign-in: only an https test address, a copy as an ordinary login, nothing switched on.
    let https = TestAccount(project: "shop", user: "dctest-shop", url: "https://staging.shop.example.com", state: "ready", created: nil)
    let local = TestAccount(project: "api", user: "dctest-api", url: "http://localhost:3000", state: "ready", created: nil)
    expect("test logins: an https test address has a browser host", https.browserHost ?? "nil", "staging.shop.example.com")
    expect("test logins: http://localhost has the local host", local.browserHost ?? "nil", "localhost")
    expect("test logins: http to another host has none", TestAccount(project: "p", user: "u", url: "http://staging.shop.example.com", state: "ready", created: nil).browserHost ?? "nil", "nil")
    expect("test logins: http://localhost.example.com has none", TestAccount(project: "p", user: "u", url: "http://localhost.example.com:3000", state: "ready", created: nil).browserHost ?? "nil", "nil")
    expect("test logins: another port has none", TestAccount(project: "p", user: "u", url: "https://staging.x.example.com:8443", state: "ready", created: nil).browserHost ?? "nil", "nil")
    let store = FakeLogins()
    let asked = Calls()
    let said = waitFor { await TestAccountsFlow.adopt(https, store: store) { h, u in asked.add([h, u]); return "pw-from-keychain" } }
    expect("test logins: adopt asks for this host and user", asked.all, ["staging.shop.example.com dctest-shop"])
    expect("test logins: adopt stores an ordinary login", store.items["staging.shop.example.com|dctest-shop"] ?? "nil", "pw-from-keychain")
    expect("test logins: adopt tells how to turn it on and does not turn it on", said.contains("Automatic") || said.contains("Automatisch"), true)
    expect("test logins: the automatic choice is untouched", store.automatic().isEmpty, true)
    _ = waitFor { await TestAccountsFlow.adopt(https, store: store) { h, u in asked.add([h, u]); return "other" } }
    expect("test logins: a second adopt reads and changes nothing", "\(asked.all.count) \(store.items["staging.shop.example.com|dctest-shop"] ?? "nil")", "1 pw-from-keychain")
    let httpOther = TestAccount(project: "p", user: "dctest-p", url: "http://staging.shop.example.com", state: "ready", created: nil)
    _ = waitFor { await TestAccountsFlow.adopt(httpOther, store: store) { _, _ in "x" } }
    expect("test logins: http to another host is not copied", store.items.count, 1)
    let pending = TestAccount(project: "w", user: "dctest-w", url: "https://staging.w.example.com", state: "missing", created: nil)
    _ = waitFor { await TestAccountsFlow.adopt(pending, store: store) { _, _ in "x" } }
    expect("test logins: an account that is not ready is not copied", store.items.count, 1)
    Tool.testRunner = { _ in Data("shop: the keychain item of dctest-shop is deleted.\n".utf8) }
    _ = waitFor { await TestAccountsFlow.remove(https, store: store) }
    expect("test logins: remove takes the copy back too", store.items.count, 0)
    _ = store.save(host: "staging.shop.example.com", user: "dctest-shop", password: "mine")
    _ = waitFor { await TestAccountsFlow.remove(https, store: store) }
    expect("test logins: remove keeps an ordinary login that was not adopted", store.items.count, 1)
    Tool.testRunner = nil

    localSignIn()
}

/// http on a local address for test accounts, in both directions: allowed for the registered account on its own local host, refused for
/// everything else. An isolated defaults suite, no keychain.
private func localSignIn() {
    let name = testSuite("dc-test-local")
    let d = UserDefaults(suiteName: name)!
    defer { d.removePersistentDomain(forName: name) }
    func page(_ s: String) -> URL? { URL(string: s) }
    let test = SavedLogin(host: "localhost", user: "dctest-shop"), real = SavedLogin(host: "localhost", user: "me")
    for h in ["localhost", "127.0.0.1", "shop.localhost", "app.shop.test", "LOCALHOST"] { expect("local host: \(h)", LocalTestSignIn.isLocalHost(h), true) }
    for h in ["localhost.example.com", "example.com", "evil-localhost", "test", ".test", "shop.test.example.com", "192.168.1.5", "127.0.0.2", "::1", "[::1]", "a..test", "shop.tést", ""] {
        expect("not a local host: \(h)", LocalTestSignIn.isLocalHost(h), false)
    }
    // before the account is registered, nothing changes: http stays refused everywhere
    expect("no test account: http://localhost is refused as a target", SessionAccess.target("http://localhost:3000", defaults: d) == nil, true)
    expect("no test account: the page does not match", BrowserCredentials.matches(page: page("http://localhost:3000/login"), entry: "localhost", defaults: d), false)
    LocalTestSignIn.register(test, defaults: d)
    // allowed: the registered account on its own local host, any port, http
    expect("registered: http://localhost:3000 is a target", SessionAccess.target("http://localhost:3000/login", defaults: d)?.host ?? "nil", "localhost")
    expect("registered: the page matches", BrowserCredentials.matches(page: page("http://localhost:5173/x"), login: test, defaults: d), true)
    expect("registered: https on that host still matches", BrowserCredentials.matches(page: page("https://localhost/x"), login: test, defaults: d), true)
    // refused: a login the person stored by hand, other hosts, names that only look local, a user or password in the address
    expect("a hand-made login on localhost gets no http", BrowserCredentials.matches(page: page("http://localhost:3000"), login: real, defaults: d), false)
    for u in ["http://shop.example.com", "http://localhost.example.com:3000", "http://127.0.0.1:3000", "http://evil.test", "http://[::1]:3000", "http://me:pw@localhost:3000", "ftp://localhost", "http://192.168.1.5"] {
        expect("registered localhost only: refused \(u)", SessionAccess.target(u, defaults: d) == nil, true)
        expect("registered localhost only: page refused \(u)", BrowserCredentials.matches(page: page(u), login: test, defaults: d), false)
    }
    expect("another local host needs its own test account", SessionAccess.target("http://shop.test", defaults: d) == nil, true)
    LocalTestSignIn.register(SavedLogin(host: "shop.test", user: "dctest-x"), defaults: d)
    expect("shop.test registered: allowed", SessionAccess.target("http://shop.test:8080", defaults: d)?.host ?? "nil", "shop.test")
    expect("shop.test registered: the other host's account does not work there", BrowserCredentials.matches(page: page("http://shop.test"), login: test, defaults: d), false)
    LocalTestSignIn.register(SavedLogin(host: "www.example.com", user: "dctest-y"), defaults: d)
    expect("only local hosts can be registered", SessionAccess.target("http://www.example.com", defaults: d) == nil, true)
    LocalTestSignIn.unregister(test, defaults: d)
    expect("removed: http is refused again", SessionAccess.target("http://localhost:3000", defaults: d) == nil, true)
    // the adopt call registers only after the login was stored
    let store = FakeLogins()
    let acct = TestAccount(project: "api", user: "dctest-api", url: "http://localhost:3000", state: "ready", created: nil)
    _ = waitFor { await TestAccountsFlow.adopt(acct, store: store, defaults: d) { _, _ in nil } }
    expect("adopt cancelled: nothing registered", LocalTestSignIn.isTestAccount(SavedLogin(host: "localhost", user: "dctest-api"), defaults: d), false)
    _ = waitFor { await TestAccountsFlow.adopt(acct, store: store, defaults: d) { _, _ in "pw" } }
    expect("adopt: the account is registered", LocalTestSignIn.isTestAccount(SavedLogin(host: "localhost", user: "dctest-api"), defaults: d), true)
    expect("adopt: and not switched on automatic", store.automatic().isEmpty, true)
}
