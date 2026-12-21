// The rules for sessions in the built-in browser (app/SessionLogins.swift): which hosts, what is asked each time, sign-in state.
import Foundation

func suite_session_logins() {
    func host(_ s: String?) -> String { SessionAccess.target(s)?.host ?? "-" }
    expect("session target: own app", host("https://Shop.example.com/a?b=c"), "shop.example.com")
    expect("session target: vercel.app is an own app", host("https://shop.vercel.app"), "shop.vercel.app")
    for u in ["http://shop.example.com", "https://me:pw@shop.example.com", "https://shop.example.com:8443", "https://github.com/x", "https://gist.github.com",
              "https://vercel.com", "https://dashboard.render.com", "https://claude.ai", "https://chatgpt.com", "file:///etc/hosts", ""] {
        expect("session target refused: \(u)", host(u), "-")
    }
    expect("session name: control and direction characters go", SessionAccess.name("a\u{202E}b\nc"), "abc")
    expect("session name: short", SessionAccess.name(String(repeating: "x", count: 200)).count, 60)
    for w in ["Delete", "Löschen", "Pay now", "Jetzt bezahlen", "Absenden", "Send", "Publish", "Veröffentlichen", "Zahlungspflichtig bestellen", "Save → https://x.test/users/delete"] {
        expect("asked each time: \(w)", SessionAccess.isSensitive(w), true)
    }
    for w in ["Next", "Weiter", "Settings", "Einstellungen", "Open menu"] { expect("covered by the approval: \(w)", SessionAccess.isSensitive(w), false) }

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
}
