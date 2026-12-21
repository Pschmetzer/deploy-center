// Test accounts (TestLogins.swift): the list from `deploys logins test list --json`, the states in words, and the calls the
// section makes: a changed command is shown and confirmed with its hash before anything runs; no yes, no run. Fake runner, no keychain.
import Foundation

private final class Calls: @unchecked Sendable {
    private let lock = NSLock(); private var list: [[String]] = []
    func add(_ a: [String]) { lock.lock(); list.append(a); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list.map { $0.joined(separator: " ") } }
}

func suite_test_logins() {
    let json = #"[{"project":"shop","user":"dctest-shop","url":"http://localhost:3000","state":"ready","created":1790000000},{"project":"api","user":null,"url":null,"state":"no-description","created":null},{"project":"web","user":"dctest-web","url":"http://localhost:3001","state":"changed","created":null}]"#
    let rows = TestAccount.parse(Data(json.utf8)) ?? []
    expect("test logins: rows read", rows.map(\.project), ["shop", "api", "web"])
    expect("test logins: junk is nil", TestAccount.parse(Data("nope".utf8)) == nil, true)
    expect("test logins: a ready account can be removed, not made", "\(rows[0].exists) \(rows[0].canCreate)", "true false")
    expect("test logins: a changed command needs a yes", "\(rows[2].needsConfirm) \(rows[2].canCreate)", "true true")
    expect("test logins: no description cannot be made", rows[1].canCreate, false)
    expect("test logins: nothing yet only without descriptions", "\(TestAccount.nothingYet([rows[1]])) \(TestAccount.nothingYet(rows)) \(TestAccount.nothingYet([]))", "true false true")
    for s in ["ready", "missing", "needs-approval", "changed", "no-description", "address-refused", "lost"] {
        let t = TestAccount(project: "p", user: nil, url: nil, state: s, created: nil).stateText
        expect("test logins: state \(s) has words", !t.isEmpty && t != s, true)
    }
    let plan = TestAccountPlan.parse(Data(#"{"command":"npm run seed","url":"http://localhost:3000","user":"dctest-web","dir":"/x/web","hash":"abc"}"#.utf8))
    expect("test logins: the question shows command, address and user", ["npm run seed", "http://localhost:3000", "dctest-web", "/x/web"].allSatisfy { plan?.question.contains($0) == true }, true)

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
}
