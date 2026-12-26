import Foundation

func suite_proton_pass() {
    func login(_ urls: String, user: String = "", email: String = "", password: String = "pw") -> String {
        #"{"id":"i","content":{"title":"t","content":{"Login":{"email":"\#(email)","username":"\#(user)","password":"\#(password)","urls":[\#(urls)]}}}}"#
    }
    let json = #"{"items":["# + [login(#""https://shop.example.com/login""#, user: "u", email: "e@example.com"),
                                 login(#""https://www.site.example.com","https://other.example.org""#, email: "mail@example.com"),
                                 login(#""https://bank.example.org""#, user: "secret"),
                                 login(#""https://shop.example.com""#, user: "empty", password: ""),
                                 login(#""https://shop.example.com""#),
                                 #"{"id":"n","content":{"content":{"Note":{}}}}"#].joined(separator: ",") + #"],"folders":[]}"#
    let hosts: Set<String> = ["shop.example.com", "site.example.com"]
    let refused = ProtonPass.report(hosts: hosts, found: ["shop.example.com"], saved: 0, failed: [("shop.example.com", "locked")])
    expect("proton: a login the keychain refused is named with the reason, not as missing there",
           refused.contains("(locked)") && refused.components(separatedBy: Demo.mask("shop.example.com")).count == 2, true)
    expectSame("proton: only own apps, the e-mail when there is no user name, www is the same site", ProtonPass.rows(Data(json.utf8), hosts: hosts),
           [.init(host: "shop.example.com", user: "u", password: "pw"), .init(host: "site.example.com", user: "mail@example.com", password: "pw"),
            .init(host: "shop.example.com", user: SavedLogin.passwordOnly, password: "pw")])
    expectSame("proton: something else is no empty vault", ProtonPass.rows(Data("Error".utf8), hosts: hosts), nil)
    expectSame("proton: vaults", ProtonPass.shares(Data(#"{"vaults":[{"name":"Personal","vault_id":"v","share_id":"s=="}]}"#.utf8)), ["s=="])
    expectSame("proton: opens the sign-in page", ProtonPass.signInURL("Please open the following URL:\n\nhttps://account.proton.me/x?y=1#z\n")?.host, "account.proton.me")
    expectSame("proton: opens nothing else", ProtonPass.signInURL("https://proton.me.example.com/ http://account.proton.me/"), nil)
    expectSame("proton: the overview asks for its sites and their central sign-in pages",
               ProtonPass.wanted(["admin.shopify.com", "ads.google.com", "shop.example.com"]),
               ["admin.shopify.com", "accounts.shopify.com", "ads.google.com", "accounts.google.com", "shop.example.com"])
    let two = #"{"items":["# + [login(#""https://accounts.google.com""#, user: "one", email: "one@example.com"),
                                login(#""https://accounts.google.com""#, email: "two@example.com", password: "pw2")].joined(separator: ",") + "]}"
    let central = ProtonPass.wanted(["ads.google.com"])
    expectSame("proton: several accounts of one host stay", ProtonPass.rows(Data(two.utf8), hosts: central)?.map(\.user), ["one", "two@example.com"])
    let asked = ProtonPass.rows(Data(two.utf8), hosts: central, account: "One@example.com")
    expectSame("proton: only the account asked for, by e-mail too, under that name", asked,
               [.init(host: "accounts.google.com", user: "one@example.com", password: "pw")])
    let all = ProtonPass.rows(Data(two.utf8), hosts: central) ?? []
    expectSame("proton: the window takes the one login", ProtonPass.pick(asked ?? [], host: "accounts.google.com", account: "one@example.com").row, asked?.first)
    expect("proton: and guesses neither between several nor without one",
           ProtonPass.pick(all, host: "accounts.google.com", account: "").row == nil && ProtonPass.pick([], host: "accounts.google.com", account: "").row == nil, true)

    typealias R = BrowserCredentials.Row
    let found = [R(host: "a.example.com", user: "Me", password: "new"), R(host: "b.example.com", user: "me", password: "1"),
                 R(host: "b.example.com", user: "Me", password: "2"), R(host: "c.example.com", user: "me", password: "3"), R(host: "c.example.com", user: "me", password: "3")]
    let split = ProtonPass.split(found, stored: [SavedLogin(host: "a.example.com", user: "me")])
    expectSame("proton: replaces nothing stored, guesses between no two passwords, takes a double once",
               [split.add.map(\.host), split.kept, split.unclear], [["c.example.com"], ["a.example.com"], ["b.example.com", "b.example.com"]])
}
