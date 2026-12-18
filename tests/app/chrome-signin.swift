// Chrome sign-in upkeep (ChromeSignIn.swift, VerificationWatch.swift): profile matching, the two-day warning, check pages.
import Foundation

func suite_chrome_signin() {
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
    expect("verify: a code field", VerificationWatch.looksLikeCheck("Welcome", codeField: true), true)
    expect("verify: a phrase", VerificationWatch.looksLikeCheck("Enter the Code we sent", codeField: false), true)
    expect("verify: German phrase", VerificationWatch.looksLikeCheck("Bestätigungscode eingeben", codeField: false), true)
    expect("verify: an ordinary page", VerificationWatch.looksLikeCheck("Your sessions", codeField: false), false)
}
