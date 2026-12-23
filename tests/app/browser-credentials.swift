// Browser logins (BrowserCredentials.swift): host matching, CSV import, the fill script. Fakes only, no keychain.
import Foundation

final class FakeLogins: LoginStore, @unchecked Sendable {
    var items: [String: String] = [:]
    func list() -> [SavedLogin] { items.keys.sorted().map { let p = $0.split(separator: "|").map(String.init); return SavedLogin(host: p[0], user: p[1]) } }
    func save(host: String, user: String, password: String) -> String? { items[host + "|" + user] = password; return nil }
    func password(for login: SavedLogin, reason: String) async -> String? { items[login.host + "|" + login.user] }
    func remove(_ login: SavedLogin) { items[login.host + "|" + login.user] = nil }
    func automatic() -> [SavedLogin] { [] }
    func setAutomatic(_ logins: [SavedLogin], reason: String) async -> String? { nil }
    func automaticPassword(for login: SavedLogin) -> String? { nil }
}

func suite_browser_credentials() {
    let page = { (s: String) in URL(string: s) }
    expect("logins: exact host matches", BrowserCredentials.matches(page: page("https://login.example.com/x"), entry: "login.example.com"), true)
    expect("logins: a parent domain does not", BrowserCredentials.matches(page: page("https://login.example.com/"), entry: "example.com"), false)
    expect("logins: a look-alike does not", BrowserCredentials.matches(page: page("https://example.com.evil.test/"), entry: "example.com"), false)
    expect("logins: plain http does not", BrowserCredentials.matches(page: page("http://example.com/"), entry: "example.com"), false)
    expect("logins: no page", BrowserCredentials.matches(page: nil, entry: "example.com"), false)
    expect("logins: host from url", BrowserCredentials.host("https://Www.Example.com/a?b") ?? "nil", "www.example.com")
    expect("logins: host from bare name", BrowserCredentials.host("example.com") ?? "nil", "example.com")
    expect("logins: app urls have no host", BrowserCredentials.host("android://abc@com.example.app/") ?? "nil", "nil")

    let csv = "name,url,username,password,note\r\nShop,https://shop.example.com/login,ann@example.com,\"pa,ss\"\"word\",\r\nBad,android://x,u,p,\r\nEmpty,https://a.example.com,,pw,\r\nTwo,example.org,bob,\"line1\nline2\",n\r\n"
    let rows = BrowserCredentials.parseCSV(csv)
    expect("csv: rows kept", rows.map(\.host), ["shop.example.com", "a.example.com", "example.org"])
    expect("csv: a password without a user name is kept", rows[1].user, SavedLogin.passwordOnly)
    expect("fill: the stand-in is never typed", BrowserCredentials.fillScript(host: "a.example.com", user: SavedLogin.passwordOnly, password: "p")!.contains(SavedLogin.passwordOnly), false)
    expect("csv: quoted comma and quote", rows[0].password, "pa,ss\"word")
    expect("csv: line break in quotes", rows[2].password, "line1\nline2")
    expect("csv: Passwords app header", BrowserCredentials.parseCSV("Title,URL,Username,Password,Notes,OTPAuth\nA,https://x.example.com,u,p,,\n").count, 1)
    expect("csv: missing columns give nothing", BrowserCredentials.parseCSV("a,b\n1,2\n").count, 0)

    let js = BrowserCredentials.fillScript(host: "example.com", user: "a\"b'</script>", password: "p\\q\n")!
    expect("fill: values are JSON, not glued code", js.contains(#"["example.com","a\"b'<\/script>","p\\q\n"]"#) || js.contains(#"["example.com","a\"b'</script>","p\\q\n"]"#), true)
    expect("fill: checks the host itself", js.contains("location.hostname"), true)
    expect("fill: never submits", js.contains("submit") || js.contains(".click("), false)

    let store = FakeLogins()
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dc-logins-\(UUID().uuidString).csv")
    try? "url,username,password\nhttps://x.example.com,u,p\n".write(to: tmp, atomically: true, encoding: .utf8)
    let msg = MainActor.assumeIsolated { BrowserLogins.importCSV(tmp, store: store) }
    try? FileManager.default.removeItem(at: tmp)
    expect("import: saved to the store", store.list().map(\.host), ["x.example.com"])
    expect("import: says to delete the CSV", msg.contains(L("Delete the CSV", "Lösche die CSV")), true)
}

func suite_browser_credentials_idn() {
    let h = BrowserCredentials.host("https://bücher.example/") ?? "nil"
    expect("logins: host is ASCII", h.allSatisfy { $0.isASCII }, true)
    expect("logins: the same site matches its saved host", BrowserCredentials.matches(page: URL(string: "https://bücher.example/x"), entry: h), true)
    let js = BrowserCredentials.fillScript(host: "example.com", user: "u", password: "p")!
    expect("fill: no blind first-field fallback", js.contains("ids[0]"), false)
}
