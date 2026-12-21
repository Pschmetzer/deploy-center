// Deploy Center — the automatic sign-in on a local http address, for test accounts only.
// The built-in browser signs in on https addresses. The one exception is the test account that `deploys logins test` made and the
// person stored for the built-in browser ("Use for sign-in …"): on http://localhost, http://127.0.0.1 and http://*.localhost or
// http://*.test (any port; those names never leave this Mac) the same sign-in may be used. Nothing else changes:
//   · http to any other host stays refused, and so does a name that only looks local (localhost.example.com, [::1]).
//   · A login counts as a test account only when this app registered it itself when it copied the account (a list of host and user
//     name in the app's settings); a login the person stored by hand for localhost is not one and gets no http.
//   · It is still off until the person ticks it under Automatic sign-in …, and it still never submits more than the one sign-in button.
// The password is not touched here: this file only decides about addresses.

import Foundation

enum LocalTestSignIn {
    static let defaultsKey = "localTestSignInAccounts"

    /// localhost, 127.0.0.1, *.localhost and *.test, spelled in ASCII letters, digits, dots and hyphens.
    static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        guard !h.isEmpty, h.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }), !h.contains("..") else { return false }
        if h == "localhost" || h == "127.0.0.1" { return true }
        return [".localhost", ".test"].contains { h.hasSuffix($0) && h.count > $0.count && !h.hasPrefix(".") }
    }

    /// The local host of an address with http or https, no user or password in it; nil for anything else.
    static func localHost(of text: String?) -> String? {
        guard let text, let u = URL(string: text), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.user == nil, u.password == nil,
              let h = URLComponents(url: u, resolvingAgainstBaseURL: false)?.encodedHost?.lowercased(), isLocalHost(h) else { return nil }
        return h
    }

    private static func entry(_ l: SavedLogin) -> String { l.host + "\n" + l.user }
    private static func all(_ d: UserDefaults) -> Set<String> { Set(d.stringArray(forKey: defaultsKey) ?? []) }

    /// Called when the app copies a test account into the built-in browser's logins (and only then).
    static func register(_ l: SavedLogin, defaults d: UserDefaults = .standard) {
        guard isLocalHost(l.host) else { return }
        d.set(all(d).union([entry(l)]).sorted(), forKey: defaultsKey)
    }

    static func unregister(_ l: SavedLogin, defaults d: UserDefaults = .standard) {
        d.set(all(d).subtracting([entry(l)]).sorted(), forKey: defaultsKey)
    }

    static func isTestAccount(_ l: SavedLogin, defaults d: UserDefaults = .standard) -> Bool { isLocalHost(l.host) && all(d).contains(entry(l)) }

    /// A test account is registered for this host.
    static func hostHasTestAccount(_ host: String, defaults d: UserDefaults = .standard) -> Bool {
        isLocalHost(host) && all(d).contains { $0.hasPrefix(host.lowercased() + "\n") }
    }

    /// An http page of exactly this local host that has a registered test account. https is not decided here (BrowserCredentials).
    static func allowsPage(_ page: URL?, host: String, defaults d: UserDefaults = .standard) -> Bool {
        guard let page, page.scheme?.lowercased() == "http", let h = localHost(of: page.absoluteString), h == host.lowercased() else { return false }
        return hostHasTestAccount(h, defaults: d)
    }

    /// For a session request: the address and host when it is http on a local host that has a registered test account.
    static func target(_ text: String?, defaults d: UserDefaults = .standard) -> (url: URL, host: String)? {
        guard let text, let u = URL(string: text), u.scheme?.lowercased() == "http", let h = localHost(of: text), hostHasTestAccount(h, defaults: d) else { return nil }
        return (u, h)
    }

    /// May this saved login be put into this page? Only a registered test account gets http, and only on its own local host.
    static func allows(page: URL?, login: SavedLogin, defaults d: UserDefaults = .standard) -> Bool {
        isTestAccount(login, defaults: d) && allowsPage(page, host: login.host, defaults: d)
    }
}
