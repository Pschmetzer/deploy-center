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
}
