// The rules for sessions in the built-in browser (app/SessionLogins.swift): which hosts, what is asked each time, sign-in state.
import Foundation
import WebKit

func suite_session_logins() {
    func host(_ s: String?) -> String { SessionAccess.target(s)?.host ?? "-" }
    expect("session target: own app", host("https://Shop.example.com/a?b=c"), "shop.example.com")
    expect("session target: vercel.app is an own app", host("https://shop.vercel.app"), "shop.vercel.app")
    for u in ["http://shop.example.com", "https://me:pw@shop.example.com", "https://shop.example.com:8443", "https://github.com/x", "https://gist.github.com",
              "https://vercel.com", "https://dashboard.render.com", "https://claude.ai", "https://chatgpt.com", "file:///etc/hosts", ""] {
        expect("session target refused: \(u)", host(u), "-")
    }
    // Every dashboard a provider links to is closed (read from providers/, so a new one is not forgotten).
    let files = (try? FileManager.default.contentsOfDirectory(atPath: "providers")) ?? []
    let text = files.compactMap { try? String(contentsOfFile: "providers/" + $0, encoding: .utf8) }.joined(separator: "\n")
    let line = try! NSRegularExpression(pattern: #"(?:dashboardUrl:|_DASHBOARD=|--dashboard).*?(https://[A-Za-z0-9.-]+\.[a-z]+)"#)
    let dashboards = Set(line.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } })
    expect("provider dashboards: found", dashboards.count >= 10, true)
    expect("provider dashboards: all closed to sessions", dashboards.filter { host($0 + "/x") != "-" }.sorted(), [String]())
    expect("session name: control and direction characters go", SessionAccess.name("a\u{202E}b\nc"), "abc")
    expect("session name: short", SessionAccess.name(String(repeating: "x", count: 200)).count, 60)
    for w in ["Delete", "Löschen", "Pay now", "Jetzt bezahlen", "Absenden", "Send", "Publish", "Veröffentlichen", "Zahlungspflichtig bestellen", "Save → https://x.test/users/delete"] {
        expect("asked each time: \(w)", SessionAccess.isSensitive(w), true)
    }
    for w in ["Redeploy", "Rollback", "Roll back", "Rolling back", "Promote to Production", "Restart", "Scale", "Disable", "Deactivate", "Rotate key",
              "Regenerate", "Archive", "Suspend", "Restore", "Zurückrollen", "Wiederherstellen", "Deaktivieren", "Neu starten", "Neustart", "Archivieren"] {
        expect("asked each time: \(w)", SessionAccess.isSensitive(w), true)
    }
    for w in ["Next", "Weiter", "Settings", "Einstellungen", "Open menu"] { expect("covered by the approval: \(w)", SessionAccess.isSensitive(w), false) }

    let good = ["url": "https://shop.example.com/hooks/", "to": "https://ads.example.com/settings?tab=a", "show": "Show key", "field": "Secret", "save": "Save"]
    func plan(_ change: [String: String]) -> SecretHandover.Plan? { SecretHandover.plan(good.merging(change) { $1 }) }
    expect("handover: both addresses are shown", plan([:])?.route, "shop.example.com/hooks\n→ ads.example.com/settings?tab=a")
    for c in [["to": "https://github.com/x"], ["url": "http://shop.example.com/hooks"], ["show": "Delete key"], ["save": "Send"], ["field": ""], ["save": "Sa\u{202E}ve"]] {
        expect("handover refused: \(c)", plan(c) == nil, true)
    }

    let stored = [SavedLogin(host: "accounts.google.com", user: "one@example.com"), SavedLogin(host: "shop.example.com", user: "u")]
    func usable(_ host: String, _ account: String) -> [String] { SessionAccess.usable(stored, on: host, account: account).map(\.user) }
    expectSame("central page: another account's login is not offered", usable("accounts.google.com", "two@example.com"), [])
    expectSame("central page: the account asked for, whatever the case", usable("accounts.google.com", "One@example.com"), ["one@example.com"])
    expectSame("no account asked, or a page of its own: as before", usable("accounts.google.com", "") + usable("shop.example.com", "two@example.com"),
               ["one@example.com", "u"])

    let t0 = Date(timeIntervalSince1970: 100_000)
    expect("open sign-in: holds 15 minutes from the last one", SessionAccess.busyUntil([t0, t0 - 3600], now: t0 + 60) == t0 + 900, true)
    expect("open sign-in: a forgotten tab holds nothing", SessionAccess.busyUntil([t0], now: t0 + 901) == nil && SessionAccess.busyUntil([], now: t0) == nil, true)

    let app = UUID(), google = UUID(), other = UUID()
    let pages: [(id: UUID, host: String?)] = [(app, "accounts.google.com"), (google, "accounts.google.com"), (other, "shop.example.com")]
    func shown(_ host: String, _ own: [String: UUID]) -> UUID? { SessionAccess.shownTab(host, own: own, pages: pages) }
    expect("shown tab: the app's own, though it stands on Google now", shown("app.example.com", ["app.example.com": app]) == app, true)
    expect("shown tab: else the central page's, else any on the site",
           shown("ads.google.com", ["accounts.google.com": google]) == google && shown("ads.google.com", [:]) == app && shown("shop.example.com", ["shop.example.com": UUID()]) == other, true)
    expect("shown tab: none", shown("nothing.example.com", [:]) == nil, true)
    func underWay(_ current: String?, reload: Bool = false, automatic: Bool = false) -> Bool {
        SessionAccess.signInUnderWay(reload: reload, current: current, host: "ads.google.com", automatic: automatic)
    }
    let at = Date(timeIntervalSince1970: 1_000_000), hold = SessionAccess.signInHold
    expect("restart waits: the file counts what the app's question counts", [SessionAccess.openUntil(signingIn: true, asking: false, waiting: [], now: at),
           SessionAccess.openUntil(signingIn: false, asking: true, waiting: [], now: at), SessionAccess.openUntil(signingIn: false, asking: false, waiting: [], now: at)],
           [at.addingTimeInterval(hold), at.addingTimeInterval(hold), nil])
    let asked = SessionAccess.loginKeys([("SIDCC", ".google.com", at)], host: "accounts.google.com")
    let after = SessionAccess.loginKeys([("SIDCC", ".google.com", at), ("LSID", "accounts.google.com", at), ("NID", ".google.com", at)], host: "accounts.google.com")
    expect("sign-in finished: a new login cookie, nothing else", [after.subtracting(asked).count, underWay("accounts.google.com") ? 1 : 0,
           SessionAccess.signInUnderWay(reload: false, current: "accounts.google.com", host: "ads.google.com", automatic: false, finished: true) ? 1 : 0], [1, 1, 0])
    expect("sign-in under way: a tab on the central page is not loaded over", underWay("accounts.google.com"), true)
    expect("sign-in under way: not with a path, the automatic sign-in, another page or no tab",
           underWay("accounts.google.com", reload: true) || underWay("accounts.google.com", automatic: true) || underWay("ads.google.com") || underWay(nil), false)
    let then = [(name: "SID", domain: ".example.com", expires: Date(timeIntervalSince1970: 9_000_000) as Date?)]
    let later = [(name: "SID", domain: ".example.com", expires: Date(timeIntervalSince1970: 9_900_000) as Date?)]
    // signed-in only with a sign of it; a passkey button beside a password field asks for nothing.
    typealias Tab = SessionAccess.Seen
    let ok = Tab(onHost: true), form = Tab(onHost: true, form: true, passkey: true), mid = Tab(onCentral: true)
    expectSame("check: unknown where nothing shows it",
               [SessionAccess.verdict([ok], kept: false), SessionAccess.verdict([Tab(onHost: true, link: true)], kept: true), SessionAccess.verdict([], kept: true)],
               ["unknown", "unknown", "unknown"])
    expectSame("check: all tabs count", [SessionAccess.verdict([ok], kept: true), SessionAccess.verdict([mid, ok], kept: true),
                SessionAccess.verdict([ok, Tab(onCentral: true, passkey: true)], kept: true), SessionAccess.verdict([mid], kept: false)],
               ["signed-in", "signed-in", "needs-person", "signed-out"])
    expectSame("check: a password form is not a passkey page", SessionAccess.verdict([form], kept: false), "signed-out")
    expectSame("check: only the site's tabs", [SessionAccess.belongs(own: false, on: "accounts.google.com", url: "https://accounts.google.com/signin?continue=https%3A%2F%2Fads.google.com%2F", host: "ads.google.com"),
                SessionAccess.belongs(own: false, on: "accounts.google.com", url: "https://accounts.google.com/signin?continue=https%3A%2F%2Fconsole.cloud.google.com%2F", host: "ads.google.com"),
                SessionAccess.belongs(own: true, on: "accounts.google.com", url: "", host: "ads.google.com")], [true, false, true])
    expect("check: only listed or stored addresses", SessionAccess.mayCheck("a.example.com", listed: ["a.example.com"], stored: [])
        && SessionAccess.mayCheck("b.example.com", listed: [], stored: ["b.example.com"]) && !SessionAccess.mayCheck("c.example.com", listed: ["a.example.com"], stored: []), true)
    expectSame("checked: a sign-in by hand drops the old verdict, also of the apps behind it",
               SessionAccess.forgetting(["ads.google.com": ["signed-out", ""], "shop.example.com": ["signed-out", ""]], "accounts.google.com").keys.sorted(), ["shop.example.com"])
    expectSame("passkey: the note ends with its tab, a refused password stays",
               SessionAccess.releasing(["a": "passkey", "b": "passkey", "c": "refused"]) { $0 == "b" }.keys.sorted(), ["b", "c"])
    MainActor.assumeIsolated { signInForms() }
    let kept = ["shop.example.com": ["signed-out", SessionAccess.fingerprint("shop.example.com", then)]]
    expectSame("checked: beats the guess while the login cookies are those of then", SessionAccess.checked(kept, "shop.example.com", then), "signed-out")
    expectSame("checked: a new sign-in ends it", SessionAccess.checked(kept, "shop.example.com", later), nil)
    func seen(_ checked: String?) -> String {
        SessionAccess.state(host: "shop.example.com", cookies: then, seenBefore: true, checked: checked, now: Date(timeIntervalSince1970: 0))
    }
    expectSame("checked: state", [seen(nil), seen("signed-out"), seen("needs-person"), seen("signed-in")], ["connected", "expired", "expired", "connected"])
    expect("passkey: Google's page, also in German", SessionAccess.wantsPasskey(url: "https://accounts.google.com/v3/signin/challenge/pk", text: "")
        && SessionAccess.wantsPasskey(url: "https://accounts.example.com/signin", text: "Use your passkey to confirm it’s really you")
        && SessionAccess.wantsPasskey(url: "https://accounts.example.com/signin", text: "Verwende deinen Passkey"), true)
    expect("passkey: not a settings page that names passkeys, not another second factor",
           SessionAccess.wantsPasskey(url: "https://shop.example.com/settings", text: "Use a passkey")
        || SessionAccess.wantsPasskey(url: "https://accounts.example.com/signin", text: "Enter the code we sent"), false)

    func always(_ kind: SessionAsk.Kind, _ host: String) -> Bool { SessionAsk(kind: kind, host: host, session: "s").canBeAlways }
    expect("always: reading and clicking", always(.read, "admin.shopify.com") && always(.act, "ads.example.com"), true)
    expect("always: not for one click, a sign-in, a bank or a mailbox", always(.click("Send"), "a.example.com") || always(.signIn, "a.example.com")
        || always(.read, "www.sparkasse.de") || always(.act, "mail.example.com"), false)
    func forAll(_ kind: SessionAsk.Kind) -> Bool { SessionAsk(kind: kind, host: "www.sparkasse.de", session: "s").answerForAll != nil }
    expect("allow everything: no window for reading, clicking or signing in", forAll(.read) && forAll(.act) && forAll(.click("Delete")) && forAll(.signIn), true)
    expect("allow everything: a missing password is still asked for", forAll(.store(proposed: false)), false)
    func picked(_ account: String) -> String {
        let two = ["alice@example.com", "bob@example.com"].map { SavedLogin(host: "a.example.com", user: $0) }
        guard case .yes(let l)? = SessionAsk(kind: .signIn, host: "a.example.com", session: "s", logins: two, account: account).answerForAll else { return "ask" }
        return l?.user ?? "-"
    }
    expect("allow everything: the login of the named account, whatever its case", picked("BOB@example.com"), "bob@example.com")
    expect("allow everything: an account that fits none of several logins is asked", picked("carl@example.com"), "ask")
    let now = Date(timeIntervalSince1970: 1_000_000), day = 86_400.0
    func state(_ name: String, _ domain: String, _ left: Double?, seen: Bool = false) -> String {
        SessionAccess.state(host: "shop.example.com", cookies: [(name, domain, left.map { now.addingTimeInterval($0) })], seenBefore: seen, now: now)
    }
    expect("state: connected", state("session-token", ".example.com", 9 * day), "connected")
    expect("state: session cookie", state("sid", "shop.example.com", nil), "connected")
    expect("state: expiring", state("auth", "shop.example.com", 2 * day), "expiring")
    expect("state: run out, seen before", state("auth", "shop.example.com", -1, seen: true), "expired")
    expect("state: another host", state("auth", "other.example.com", 9 * day), "missing")
    expect("state: host-only parent cookie does not count", state("auth", "example.com", 9 * day), "missing")
    expect("state: a CSRF token is no sign-in", state("__Host-authjs.csrf-token", "shop.example.com", 9 * day), "missing")
    expect("worse: connected to expired", SessionAccess.newlyBad(old: ["a": "connected"], new: ["a": "expired"]), true)
    expect("worse: still missing is not news", SessionAccess.newlyBad(old: ["a": "missing"], new: ["a": "missing", "b": "missing"]), false)
    expect("scripts never submit", [SessionAccess.read, SessionAccess.click, SessionAccess.type].contains { $0.contains("submit(") }, false)
    expect("only the click script clicks", [SessionAccess.read, SessionAccess.type].contains { $0.contains(".click(") }, false)

    // The automatic sign-in: what is ticked at first, one login a host, the log, the script.
    let shop = SavedLogin(host: "shop.example.com", user: "a"), shop2 = SavedLogin(host: "shop.example.com", user: "b")
    let all = [shop, shop2] + ["my-bank.example.com", "mail.example.com", "www.paypal.com", "github.com"].map { SavedLogin(host: $0, user: "a") }
    expect("automatic: bank, mail, payment and closed hosts are not ticked", AutoLogins.preselection(all, own: Set(all.map(\.host))), [shop])
    expect("automatic: a site that is not one of the own apps is not ticked", AutoLogins.preselection(all, own: ["other.example.com"]), [])
    expect("automatic: a closed host cannot be chosen", AutoLogins.possible(all).contains { $0.host == "github.com" }, false)
    expect("automatic: one login a host", AutoLogins.toggled(shop2, true, in: [shop]), [shop2])
    expect("automatic: unticked", AutoLogins.toggled(shop, false, in: [shop]), [])
    expect("automatic: a refused password is for the person", AutoLogins.todo("rejected") != nil && AutoLogins.todo("signed-in") == nil, true)
    let log = FileManager.default.temporaryDirectory.appendingPathComponent("logins-\(UUID().uuidString)/logins.log")
    AutoLogins.log("shop.example.com", "page: ok", session: "Task", file: log, now: now)
    AutoLogins.log("shop.example.com", "click: ok", session: "Task", file: log, now: now)
    expect("automatic: log lines", try? String(contentsOf: log, encoding: .utf8),
           "1970-01-12T13:46:40Z\tshop.example.com\tpage: ok\tTask\n1970-01-12T13:46:40Z\tshop.example.com\tclick: ok\tTask\n")
    expect("automatic: log is private", (try? FileManager.default.attributesOfItem(atPath: log.path))?[.posixPermissions] as? Int, 0o600)
    try? FileManager.default.removeItem(at: log.deletingLastPathComponent())
    expect("session state: signed in without a cookie", SessionAccess.state(host: "shop.example.com", cookies: [], seenBefore: true, inStorage: true, now: now), "connected")
    expect("central sign-in: Google and Shopify", ["ads.google.com", "console.cloud.google.com", "admin.shopify.com"].map { SessionAccess.central(for: $0) ?? "-" },
           ["accounts.google.com", "accounts.google.com", "accounts.shopify.com"])
    expect("central sign-in: not for the page itself or a look-alike", ["accounts.google.com", "accounts.shopify.com", "google.com.example.com", "notgoogle.com", "shop.example.com"]
        .compactMap { SessionAccess.central(for: $0) }, [String]())
    let central = SavedLogin(host: "accounts.google.com", user: "Ads@example.com")
    expect("central sign-in: the same account, or an entry without one", ["ads@example.com", "", "Owner"].allSatisfy { SessionAccess.fits(central, account: $0) }, true)
    expect("central sign-in: never as another account", SessionAccess.fits(central, account: "cloud@example.com"), false)
    expect("automatic: the script never reads a password", AutoLogins.submit.contains("pw[0].value"), false)
}

/// Only a visible sign-in form counts, on made-up pages in a real web view.
@MainActor private func signInForms() {
    var done = false
    Task { @MainActor in await signInFormChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor private func signInFormChecks() async {
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
    var found: [Bool] = []
    for body in [#"<form><input type=email><input type=password></form>"#, #"<form><input type=password style="display:none"></form><p>a</p>"#,
                 #"<form><input type=password autocomplete=current-password><input type=password autocomplete=new-password></form>"#,
                 #"<form><input type=password autocomplete=new-password></form>"#] {
        web.loadHTMLString("<!doctype html><body>\(body)</body>", baseURL: URL(string: "https://shop.example.com/x"))
        for _ in 0..<250 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if !web.isLoading, (try? await web.evaluateJavaScript("document.body && document.body.children.length")) as? Int ?? 0 > 0 { break }
        }
        let r = try? await web.callAsyncJavaScript(SessionAccess.look, arguments: ["host": "shop.example.com"], in: nil, contentWorld: .defaultClient)
        found.append((r as? [String: Any])?["signIn"] as? Bool ?? false)
    }
    expectSame("check: only a visible sign-in form, no password change", found, [true, false, false, false])
}
