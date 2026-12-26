// The rules for sessions in the built-in browser (app/SessionLogins.swift): which hosts, what is asked each time, sign-in state.
import Foundation
import WebKit
import AppKit

@MainActor func suite_session_logins() {
    actsPerForm()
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

/// The click and type scripts on made-up pages in a real web view.
@MainActor private func actsPerForm() {
    var done = false
    Task { @MainActor in await actsPerFormChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor private func actsPerFormChecks() async {
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
    func load(_ body: String, _ path: String = "settings") async {
        web.loadHTMLString("<!doctype html><title>Shop</title><body>\(body)</body>", baseURL: URL(string: "https://shop.example.com/\(path)"))
        for _ in 0..<250 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if !web.isLoading, (try? await web.evaluateJavaScript("document.body && document.body.children.length")) as? Int ?? 0 > 0 { return }
        }
    }
    func run(_ script: String, _ args: [String: Any]) async -> String {
        let r = try? await web.callAsyncJavaScript(script, arguments: args.merging(["host": "shop.example.com"]) { a, _ in a }, in: nil, contentWorld: .defaultClient)
        return (r as? [String: Any])?["result"] as? String ?? "failed"
    }
    func component(_ inner: String, _ light: String = "") -> String {
        "<div id=host>\(light)</div><script>document.getElementById('host').attachShadow({mode: 'open'}).innerHTML = '\(inner)'</script>"
    }
    func type(_ field: String) async -> String { await run(SessionAccess.type, ["wanted": field, "text": "x"]) }
    func click(_ text: String) async -> String { await run(SessionAccess.click, ["wanted": text, "row": "", "expected": ""]) }

    await load(#"<form><input aria-label="Shop name"><button>Save name</button></form><form id="t"><input aria-label="Label"><input type="password" aria-label="API token" value="hidden-value"><button>Store</button></form><button form="t">Outside store</button><a href="/help">Help</a>"#)
    expectSame("per form: a field and button beside a token form", [await type("Shop name"), await click("Save name"), await click("Help")], ["ok", "found", "secret-form"])
    expectSame("per form: nothing in the token form, also by the form attribute", [await type("Label"), await click("Store"), await click("Outside store")],
               ["secret-form", "secret-form", "secret-form"])
    let read = (try? await web.callAsyncJavaScript(SessionAccess.read, arguments: ["host": "shop.example.com"], in: nil, contentWorld: .defaultClient)) as? [String: Any] ?? [:]
    expect("per form: the token field is neither named nor read",
           !((read["fields"] as? [String] ?? ["API token"]).contains("API token")) && !((read["text"] as? String ?? "hidden-value").contains("hidden-value")), true)

    await load(#"<form><input aria-label="Email" type="email"><input type="password" aria-label="Password"></form><form><input aria-label="Search"></form>"#, "welcome")
    expectSame("per form: a sign-in form closes the page", await type("Search"), "password-page")
    await load(#"<form><input type="password" aria-label="New one"></form><form><input aria-label="Search"></form>"#, "account/password")
    expectSame("per form: a password page is closed", await type("Search"), "password-page")

    await load(#"<div><input aria-label="Name"><button>Apply</button><input aria-label="Token"></div>"#)
    expectSame("per form: without a form, closed", [await type("Name"), await click("Apply")], ["secret-form", "secret-form"])
    // Nothing that shows the password: the box outside the form is closed, and a field stays secret when the page makes it text.
    await load(#"<form><input type="password" id="p" aria-label="API token"></form><label><input type="checkbox" onclick="document.getElementById('p').type='text'">Show</label><form><input aria-label="Name"></form>"#)
    expectSame("per form: no show-password box outside the form", await click("Show"), "secret-form")
    await load(#"<form><input type="password" id="p" aria-label="Value"></form>"#)
    _ = await run(SessionAccess.read, [:])
    _ = try? await web.evaluateJavaScript("document.getElementById('p').type = 'text'; 1")
    expectSame("per form: once secret, secret", await type("Value"), "password-page")
    await load(#"<div><section><input type="password" aria-label="API token"></section><section><button>Save</button></section></div>"#)
    expectSame("per form: no save button in a section next to a field without a form", await click("Save"), "secret-form")
    await load(#"<form><input type="password" aria-label="API token"></form><a href="/x">Apply</a><form><input type="checkbox" aria-label="Weekly mail"><button type="button">Reveal</button><button>Send form</button></form>"#)
    expectSame("per form: no link outside a form", await click("Apply"), "secret-form")
    expectSame("per form: in the allowed form only boxes and the submit button", [await click("Weekly mail"), await click("Reveal"), await click("Send form")], ["found", "secret-form", "found"])
    // A sign-in form closes the page, whatever else is on it and however the page calls itself.
    for secret in [#"<input type="password" aria-label="Password">"#, #"<input type="password" autocomplete="new-password">"#, #"<input type="password">"#, #"<input autocomplete="one-time-code">"#] {
        await load("<h3>Welcome</h3><input type=search aria-label=Find><input type=email aria-label=Newsletter><div><input type=email aria-label=Email>\(secret)</div><form><input aria-label=Name></form>", "welcome")
        expectSame("per form: a sign-in page without a form element", await type("Name"), "password-page")
    }
    // Settings with a password field only inside a component do not read as signed out.
    await load(component("<form><input type=password aria-label=Secret></form>"))
    let inner = (try? await web.callAsyncJavaScript(SessionAccess.read, arguments: ["host": "shop.example.com"], in: nil, contentWorld: .defaultClient)) as? [String: Any] ?? [:]
    expect("per form: a component's password field is not a sign-in form", inner["signIn"] as? Bool, false)
    // The handover script runs beside the shared one: nothing is declared twice.
    await load(#"<form><input type="password" aria-label="API key"><button>Save key</button></form>"#)
    expectSame("handover: the write script runs", await run(SecretHandover.write, ["path": "/settings", "field": "API key", "save": "Save key", "key": ""]), "ok")

    // Web components: an open shadow root is looked into, with the same locks.
    await load(component("<div><button><slot></slot></button></div>", "Save rate"))
    expectSame("shadow: a component's button is found by its text", await click("Save rate"), "found")
    await load("<form><input aria-label=Search></form>" + component("<form><input aria-label=Name><input type=password aria-label=Secret><button>Store</button></form>"))
    expectSame("shadow: a password in a component locks its form, not the page", [await click("Store"), await type("Name"), await type("Search")],
               ["secret-form", "secret-form", "ok"])
    await load("<form><input type=password aria-label=Secret>" + component("<button>Go</button>") + "</form>")
    expectSame("shadow: a component inside the form belongs to it", await click("Go"), "secret-form")
    await load("<iframe width=200 height=100></iframe>")
    expectSame("shadow: says when the page has parts out of reach", await click("Save"), "out-of-reach")
}
