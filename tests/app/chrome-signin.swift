// Chrome sign-in upkeep (ChromeSignIn.swift, VerificationWatch.swift): profile matching, the two-day warning, check pages.
import Foundation
import SQLite3

@MainActor func suite_chrome_signin() {
    let ps = [ChromeProfile(id: "Default", name: "A", email: "one@example.test"), ChromeProfile(id: "Profile 1", name: "B", email: "Two@Example.test")]
    expect("chrome: match by e-mail, case ignored", ChromeSignIn.suggest(email: "two@example.test", label: nil, in: ps)?.id ?? "-", "Profile 1")
    expect("chrome: the label counts when it is an address", ChromeSignIn.suggest(email: nil, label: "one@example.test", in: ps)?.id ?? "-", "Default")
    expect("chrome: no address, no guess", ChromeSignIn.suggest(email: nil, label: "Work", in: ps) == nil, true)
    expect("chrome: no match, no guess", ChromeSignIn.suggest(email: "x@example.test", label: nil, in: ps) == nil, true)
    let now = Date()
    expect("chrome: warns inside two days", ChromeSignIn.warns(now.addingTimeInterval(86_400), now: now), true)
    expect("chrome: no warning at three days", ChromeSignIn.warns(now.addingTimeInterval(3 * 86_400), now: now), false)
    func cookie(_ n: String, _ d: Date?) -> HTTPCookie {
        var p: [HTTPCookiePropertyKey: Any] = [.domain: "claude.ai", .path: "/", .name: n, .value: "x"]
        if let d { p[.expires] = d }
        return HTTPCookie(properties: p)!
    }
    let early = now.addingTimeInterval(5_000), late = now.addingTimeInterval(90_000)
    let e = ChromeSignIn.earliest([cookie("sessionKey", late), cookie("session-two", early), cookie("theme", now.addingTimeInterval(10))])
    expect("chrome: earliest end of the session cookies only", abs((e?.timeIntervalSince(now) ?? 0) - 5_000) <= 1.5, true)   // the cookie keeps whole seconds
    expect("chrome: none without an end", ChromeSignIn.earliest([cookie("sessionKey", nil)]) == nil, true)
    typealias Row = ChromeCookieImport.Row
    func row(_ h: String, _ n: String, _ v: String, _ used: Int64, end: Date? = nil) -> Row {
        Row(host: h, name: n, path: "/", value: v, secure: true, httpOnly: true, expires: end.map { Int64(($0.timeIntervalSince1970 + 11_644_473_600) * 1_000_000) } ?? 0, used: used)
    }
    let a = [row("app.example.test", "session", "a", 5), row("other.test", "session", "x", 99)], b = [row(".example.test", "auth-token", "b", 7), row("app.example.test", "theme", "t", 1)]
    func values(_ p: [[Row]]) -> [String] { ChromeCookieImport.pick("app.example.test", from: p).compactMap(\.value) }
    expect("chrome: of two signed-in profiles the one used last, never mixed", values([a, b]) == ["b", "t"], true)
    expect("chrome: a profile without a sign-in is passed over", values([a, [row("app.example.test", "theme", "t", 50)]]) == ["a"], true)
    expect("chrome: an ended sign-in counts for nothing", values([[row("app.example.test", "session", "o", 9, end: now.addingTimeInterval(-60))]]).isEmpty, true)
    expect("chrome: a public suffix is not a parent", ChromeCookieImport.parents("shop.example.co.uk") == ["shop.example.co.uk", "example.co.uk"], true)
    expect("chrome: the domains that can hold the cookies", ChromeCookieImport.parents("a.b.example.test") == ["a.b.example.test", "b.example.test", "example.test"], true)
    var db: OpaquePointer?
    sqlite3_open(":memory:", &db)
    let many = (0..<40).map { "a-rather-long-name-\($0).example.test" }
    sqlite3_exec(db, "CREATE TABLE cookies (host_key, name, path, value, encrypted_value, is_secure, is_httponly, expires_utc, last_access_utc)", nil, nil, nil)
    for h in [many[0], many[20], "x." + many[39], "other.test"] { sqlite3_exec(db, "INSERT INTO cookies (host_key) VALUES ('\(h)')", nil, nil, nil) }
    let q = db.flatMap { ChromeCookieImport.query($0, many) }
    var hits = 0
    while sqlite3_step(q) == SQLITE_ROW { hits += 1 }
    sqlite3_finalize(q); sqlite3_close(db)
    expect("chrome: many domains in one question", hits, 3)
    expect("chrome: the console is claude.com alone", ChromeCookieImport.Target.console.domains == ["claude.com"], true)
    expect("verify: a code field", VerificationWatch.looksLikeCheck("Welcome", codeField: true), true)
    expect("verify: a phrase", VerificationWatch.looksLikeCheck("Enter the Code we sent", codeField: false), true)
    expect("verify: German phrase", VerificationWatch.looksLikeCheck("Bestätigungscode eingeben", codeField: false), true)
    expect("verify: a chat title with a phrase is no check", VerificationWatch.looksLikeCheck("Two-factor setup ideas", codeField: false, path: "/chat/abc"), false)
    expect("verify: a phrase on a login path", VerificationWatch.looksLikeCheck("Two-factor", codeField: false, path: "/login/verify"), true)
    expect("verify: a bot check title anywhere", VerificationWatch.looksLikeCheck("Just a moment...", codeField: false, path: "/chat/abc"), true)
    expect("verify: an ordinary page", VerificationWatch.looksLikeCheck("Your sessions", codeField: false), false)
    expect("chrome: still signed out says to sign in in Chrome first", ChromeSignIn.chromeSignedOut(["Work"]).contains("Work"), true)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chrome-forget-\(UUID().uuidString)")
    setenv("DEPLOYS_CONFIG", dir.path, 1)
    defer { unsetenv("DEPLOYS_CONFIG"); try? FileManager.default.removeItem(at: dir) }
    let signIn = ChromeSignIn()
    signIn.file.known = ["acme": 5, ChromeSignIn.chatGPTID: 0]
    signIn.forget("acme")
    expect("chrome: a sign-out on purpose is not remembered", ChromeSignInFile.load().known.keys.sorted(), [ChromeSignIn.chatGPTID])
}
