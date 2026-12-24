// Deploy Center — sign-in details for the built-in browser. They live only in the macOS keychain (an internet password
// per host, read back only after Touch ID or the Mac's password); there is no vault, no file, nothing in a log, the
// journal or on a command line. A click on "Fill in" puts them into the login form of the open page, and only when the
// page's host is exactly the stored host; nothing is submitted. For the sites the person chose for the automatic sign-in
// (AutoLogins.swift, one Touch ID for the whole choice) a second item exists that this app reads without asking. Importing a CSV that Chrome or the Passwords app exported
// reads that file once and keeps nothing of it.

import Foundation
import Security
import LocalAuthentication
import WebKit
import AppKit
import UniformTypeIdentifiers

struct SavedLogin: Identifiable, Hashable, Sendable {
    let host: String
    let user: String
    var id: String { host + "\n" + user }
    /// Stands in for the user name on a site that asks for a password alone. Shown in lists, never typed into a page.
    static let passwordOnly = "(password only)"
}

enum BrowserCredentials {
    // MARK: pure helpers (tested)

    /// The host of a page address or a bare host name, lower case; nil when there is none.
    static func host(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let withScheme = t.contains("://") ? t : "https://" + t
        guard let c = URLComponents(string: withScheme), ["http", "https"].contains(c.scheme?.lowercased() ?? ""),
              let h = c.encodedHost?.lowercased(), !h.isEmpty, h.allSatisfy({ $0.isASCII }),   // ASCII (punycode) form, so saving and matching agree
              h.contains(".") || h == "localhost" else { return nil }
        return h
    }

    /// May the saved login of `entry` be put into a page of `page`? Exact host, https only. No parent or sibling domains.
    /// The one exception: http on a local host that has a registered test account (LocalTestSignIn).
    static func matches(page: URL?, entry: String, defaults: UserDefaults = .standard) -> Bool {
        if LocalTestSignIn.allowsPage(page, host: entry, defaults: defaults) { return true }
        guard let page, page.scheme?.lowercased() == "https", let h = URLComponents(url: page, resolvingAgainstBaseURL: false)?.encodedHost?.lowercased() else { return false }
        return h == entry.lowercased()
    }

    /// The same for one saved login: on an http page only a registered test account may be filled in.
    static func matches(page: URL?, login: SavedLogin, defaults: UserDefaults = .standard) -> Bool {
        if page?.scheme?.lowercased() == "http" { return LocalTestSignIn.allows(page: page, login: login, defaults: defaults) }
        return matches(page: page, entry: login.host, defaults: defaults)
    }

    struct Row: Equatable { let host: String; let user: String; let password: String }

    /// Rows of an exported password CSV (Chrome: name,url,username,password,note; Passwords app: Title,URL,Username,Password,…).
    /// Needs the columns url, username and password; rows without a usable host or password are skipped.
    static func parseCSV(_ text: String) -> [Row] {
        let table = records(text)
        guard let head = table.first else { return [] }
        let names = head.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard let u = names.firstIndex(of: "url"), let n = names.firstIndex(of: "username"), let p = names.firstIndex(of: "password") else { return [] }
        var rows: [Row] = []
        for r in table.dropFirst() where r.count > max(u, n, p) {
            guard let h = host(r[u]), !r[p].isEmpty else { continue }
            rows.append(Row(host: h, user: r[n].isEmpty ? SavedLogin.passwordOnly : r[n], password: r[p]))
        }
        return rows
    }

    /// RFC 4180: quoted fields, doubled quotes, line breaks inside quotes.
    private static func records(_ text: String) -> [[String]] {
        var out: [[String]] = [], row: [String] = [], field = "", quoted = false
        var chars = Array(text.unicodeScalars.map(Character.init))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        func endRow() { row.append(field); field = ""; if !(row.count == 1 && row[0].isEmpty) { out.append(row) }; row = [] }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false } }
                else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" || c == "\r\n" { endRow() }
            else if c == "\r" { if i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }; endRow() }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return out
    }

    /// The script that fills the login form of the main frame. Values travel as one JSON array, never glued into code.
    /// It refuses on its own when the page's host is not `host`; it never submits.
    static func fillScript(host: String, user: String, password: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [host, user == SavedLogin.passwordOnly ? "" : user, password]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return """
        (function(a){var host=a[0],user=a[1],pass=a[2];
        var local=/^(localhost|127\\.0\\.0\\.1|[a-z0-9.-]+\\.(localhost|test))$/.test(host);
        if(!(location.protocol==='https:'||(local&&location.protocol==='http:'))||location.hostname.toLowerCase()!==host)return 'host';
        function vis(e){var r=e.getBoundingClientRect();return r.width>8&&r.height>0&&getComputedStyle(e).visibility!=='hidden'
        &&!e.closest('[aria-hidden=true]')&&(!e.checkVisibility||e.checkVisibility({opacityProperty:true}))}
        function set(e,v){var d=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value');d.set.call(e,v);
        e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}))}
        var inputs=[].slice.call(document.querySelectorAll('input')).filter(function(e){return !e.disabled&&!e.readOnly&&vis(e)});
        var pw=inputs.filter(function(e){return e.type==='password'})[0];
        var names=/^(text|email|tel|)$/;
        var ids=inputs.filter(function(e){return names.test(e.type)});
        var u=null;
        if(pw){var scope=pw.form?[].slice.call(pw.form.querySelectorAll('input')):inputs;
        var before=ids.filter(function(e){return scope.indexOf(e)>=0&&e.compareDocumentPosition(pw)&Node.DOCUMENT_POSITION_FOLLOWING});u=before[before.length-1]||null}
        else{u=ids.filter(function(e){return /user|mail|login|email/i.test((e.name||'')+(e.id||'')+(e.autocomplete||'')+(e.type||''))})[0]||null}
        if(u&&user)set(u,user);
        if(pw)set(pw,pass);
        return pw?(u?'both':'password'):(u?'user':'none')})(\(json))
        """
    }

    /// What the script answered, as a sentence for the person.
    static func fillMessage(_ answer: String) -> String {
        switch answer {
        case "both", "password": return L("Filled in. Check the page and sign in yourself.", "Ausgefüllt. Seite prüfen und selbst anmelden.")
        case "user": return L("Filled in the user name only; no password field on this page yet.", "Nur den Benutzernamen ausgefüllt; auf dieser Seite gibt es noch kein Passwortfeld.")
        case "cancelled": return L("Cancelled or not found in the keychain.", "Abgebrochen oder nicht im Schlüsselbund gefunden.")
        case "host": return L("This page is not the saved site. Nothing was filled in.", "Diese Seite ist nicht die gespeicherte. Nichts ausgefüllt.")
        default: return L("No login form found on this page.", "Kein Anmeldeformular auf dieser Seite gefunden.")
        }
    }
}

// MARK: - keychain

/// Where the logins are kept. The real one is the keychain; tests use a fake.
protocol LoginStore {
    func list() -> [SavedLogin]
    func save(host: String, user: String, password: String) -> String?
    func password(for login: SavedLogin, reason: String) async -> String?
    func remove(_ login: SavedLogin)
    /// The logins chosen for the automatic sign-in, at most one per host.
    func automatic() -> [SavedLogin]
    /// Makes exactly these automatic. A new one among them needs Touch ID, once for all. Returns an error text, or nil.
    func setAutomatic(_ logins: [SavedLogin], reason: String) async -> String?
    /// The password without asking; nil unless the login is automatic.
    func automaticPassword(for login: SavedLogin) -> String?
    /// Logins saved before the index existed: list() cannot see them until reindex().
    var needsReindex: Bool { get }
    /// Touch ID once, then every saved login is in list(). False when the person cancels.
    func reindex(reason: String) async -> Bool
}

extension LoginStore {
    var needsReindex: Bool { false }
    func reindex(reason: String) async -> Bool { true }
}

struct KeychainLogins: LoginStore {
    private static let label = "Deploy Center browser login"
    private static let automaticLabel = "Deploy Center automatic login"
    private static let indexLabel = "Deploy Center login index"
    private static let indexedKey = "loginsIndexed"

    private func base(_ host: String, _ user: String? = nil) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: host,
                                kSecAttrProtocol as String: kSecAttrProtocolHTTPS, kSecAttrLabel as String: Self.label]
        if let user { q[kSecAttrAccount as String] = user }
        return q
    }

    /// Hosts and user names only. This never returns a password and never asks for Touch ID.
    /// The protected keychain hides an item with a Touch ID lock altogether, host and user name too, so each has an index item without
    /// the lock and without a password. The first query finds the unlocked items of the login keychain.
    func list() -> [SavedLogin] {
        Array(Set(list(Self.label) + list(Self.indexLabel))).sorted { ($0.host, $0.user) < ($1.host, $1.user) }
    }

    private func indexBase(_ host: String, _ user: String) -> [String: Any] {
        var q = base(host, user)
        q[kSecAttrLabel as String] = Self.indexLabel
        q[kSecAttrPath as String] = "index"   // part of the item's identity, unlike the label
        return q
    }

    private func index(_ host: String, _ user: String) {
        var add = indexBase(host, user)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecUseDataProtectionKeychain as String] = true
        SecItemAdd(add as CFDictionary, nil)   // there already, or no protected keychain (then list() sees the item itself)
    }

    private func protectedItems(_ ctx: LAContext) -> (status: OSStatus, logins: [SavedLogin]) {
        let q: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrLabel as String: Self.label,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll,
                                kSecUseDataProtectionKeychain as String: true, kSecUseAuthenticationContext as String: ctx]
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        return (s, (out as? [[String: Any]] ?? []).compactMap(Self.login))
    }

    private static func login(_ i: [String: Any]) -> SavedLogin? {
        guard let h = i[kSecAttrServer as String] as? String, let u = i[kSecAttrAccount as String] as? String else { return nil }
        return SavedLogin(host: h, user: u)
    }

    var needsReindex: Bool {
        guard !UserDefaults.standard.bool(forKey: Self.indexedKey) else { return false }
        let ctx = LAContext()
        ctx.interactionNotAllowed = true
        return protectedItems(ctx).status == errSecInteractionNotAllowed
    }

    func reindex(reason: String) async -> Bool {
        let ctx = LAContext()
        guard (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else { return false }
        let found = protectedItems(ctx)
        guard found.status == errSecSuccess else { return false }
        found.logins.forEach { index($0.host, $0.user) }
        UserDefaults.standard.set(true, forKey: Self.indexedKey)
        return true
    }

    private func list(_ label: String) -> [SavedLogin] {
        var q: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrLabel as String: label,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll,
                                kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip]
        var found: [SavedLogin] = []
        for dataProtection in [true, false] {
            q[kSecUseDataProtectionKeychain as String] = dataProtection
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] else { continue }
            found += items.compactMap(Self.login)
        }
        return Array(Set(found)).sorted { ($0.host, $0.user) < ($1.host, $1.user) }
    }

    /// Stores the password so that reading it needs Touch ID or the Mac's password. Returns an error text, or nil.
    func save(host: String, user: String, password: String) -> String? {
        guard let data = password.data(using: .utf8), !user.isEmpty, !host.isEmpty else { return L("Host, user and password are needed.", "Host, Benutzer und Passwort sind nötig.") }
        update(automaticBase(host, user), data)   // a changed password counts for the automatic sign-in too
        // Replace in place: a failed add must never cost the password that is already stored.
        if update(base(host, user), data) { index(host, user); return nil }
        var add = base(host, user)
        add[kSecValueData as String] = data
        var err: Unmanaged<CFError>?
        if let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, &err) {
            var protected = add
            protected[kSecAttrAccessControl as String] = access
            protected[kSecUseDataProtectionKeychain as String] = true
            let s = SecItemAdd(protected as CFDictionary, nil)
            if s == errSecSuccess { index(host, user); return nil }
            if s != errSecMissingEntitlement { return L("The keychain refused (\(s)).", "Der Schlüsselbund hat abgelehnt (\(s)).") }
        }
        // An app without the keychain-access-groups entitlement cannot use the protected keychain: the item goes into the
        // login keychain instead and password(for:) asks for Touch ID itself before it reads.
        let s = SecItemAdd(add as CFDictionary, nil)
        return s == errSecSuccess ? nil : L("The keychain refused (\(s)).", "Der Schlüsselbund hat abgelehnt (\(s)).")
    }

    /// The password, after Touch ID or the Mac's password. nil when the person cancels or the item is gone.
    func password(for login: SavedLogin, reason: String) async -> String? {
        let ctx = LAContext()
        ctx.localizedReason = reason
        // The login keychain has no per-item biometry here, so the check is ours; the protected keychain asks again itself.
        let ok: Bool = await withCheckedContinuation { c in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { good, _ in c.resume(returning: good) }
        }
        return ok ? read(base(login.host, login.user), ctx) : nil
    }

    @discardableResult private func update(_ query: [String: Any], _ data: Data) -> Bool {
        [true, false].contains { dataProtection in
            var q = query
            q[kSecUseDataProtectionKeychain as String] = dataProtection
            return SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
        }
    }

    private func read(_ query: [String: Any], _ ctx: LAContext) -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecUseAuthenticationContext as String] = ctx
        for dataProtection in [true, false] {
            q[kSecUseDataProtectionKeychain as String] = dataProtection
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return String(data: d, encoding: .utf8) }
        }
        return nil
    }

    func remove(_ login: SavedLogin) {
        delete(base(login.host, login.user)); delete(automaticBase(login.host, login.user)); delete(indexBase(login.host, login.user))
    }

    private func delete(_ query: [String: Any]) {
        for dataProtection in [true, false] {
            var q = query
            q[kSecUseDataProtectionKeychain as String] = dataProtection
            SecItemDelete(q as CFDictionary)
        }
    }

    // MARK: the automatic sign-in: a copy without the Touch ID lock. That the copy exists is the choice itself, so no settings
    // file another program could write decides about it.

    private func automaticBase(_ host: String, _ user: String) -> [String: Any] {
        var q = base(host, user)
        q[kSecAttrLabel as String] = Self.automaticLabel
        q[kSecAttrPath as String] = "automatic"   // part of the item's identity, unlike the label
        return q
    }

    func automatic() -> [SavedLogin] { list(Self.automaticLabel) }

    func setAutomatic(_ logins: [SavedLogin], reason: String) async -> String? {
        let old = Set(automatic()), new = Set(logins)
        for l in old.subtracting(new) { delete(automaticBase(l.host, l.user)) }
        let added = new.subtracting(old)
        guard !added.isEmpty else { return nil }
        let ctx = LAContext()
        guard (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else {
            return L("Cancelled. No site was added.", "Abgebrochen. Keine Seite kam dazu.")
        }
        var failed: [String] = []
        for l in added {
            guard let data = read(base(l.host, l.user), ctx)?.data(using: .utf8) else { failed.append(l.host); continue }
            var add = automaticBase(l.host, l.user)
            add[kSecValueData as String] = data
            var protected = add
            protected[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            protected[kSecUseDataProtectionKeychain as String] = true
            var s = SecItemAdd(protected as CFDictionary, nil)
            if s == errSecMissingEntitlement { s = SecItemAdd(add as CFDictionary, nil) }   // as in save
            if s != errSecSuccess { failed.append(l.host) }
        }
        return failed.isEmpty ? nil : L("Not possible for: ", "Nicht möglich für: ") + failed.sorted().joined(separator: ", ")
    }

    func automaticPassword(for login: SavedLogin) -> String? {
        let ctx = LAContext()
        ctx.interactionNotAllowed = true
        return read(automaticBase(login.host, login.user), ctx)
    }
}

// MARK: - actions used by the browser bar

@MainActor enum BrowserLogins {
    static let store: LoginStore = KeychainLogins()

    /// What is asked before a saved login is deleted. Pure.
    static func removeQuestion(_ login: SavedLogin, automatic: Bool) -> (title: String, text: String) {
        let host = Demo.mask(login.host)
        let who = login.user == SavedLogin.passwordOnly ? host : L("\(Demo.mask(login.user)) on \(host)", "\(Demo.mask(login.user)) auf \(host)")
        var text = L("This cannot be undone.", "Das lässt sich nicht rückgängig machen.")
        if automatic { text += L(" The automatic sign-in with it ends too.", " Auch die automatische Anmeldung damit endet.") }
        return (L("Delete the password for \(who)?", "Passwort für \(who) löschen?"), text)
    }

    /// Deletes a saved login after a yes. True when it was deleted.
    static func remove(_ login: SavedLogin, store: LoginStore? = nil, confirm: @MainActor (String, String) -> Bool = askDelete) -> Bool {
        let store = store ?? BrowserLogins.store
        let q = removeQuestion(login, automatic: store.automatic().contains(login))
        guard confirm(q.title, q.text) else { return false }
        store.remove(login)
        return true
    }

    private static func askDelete(_ title: String, _ text: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        // The safe answer is the default (Return); deleting is the second button.
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Delete", "Löschen")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn
    }

    /// Fills the open page with `login`. Only on the person's click; checks the host here and again inside the page.
    static func fill(_ login: SavedLogin, in web: WKWebView, store: LoginStore? = nil) async -> String {
        BrowserCredentials.fillMessage(await fillAnswer(login, in: web, store: store))
    }

    /// The same with the bare answer: both | password | user | host | none | cancelled.
    /// `automatic`: without Touch ID, only for a login the person made automatic.
    static func fillAnswer(_ login: SavedLogin, in web: WKWebView, automatic: Bool = false, store: LoginStore? = nil) async -> String {
        let store = store ?? BrowserLogins.store
        guard BrowserCredentials.matches(page: web.url, login: login) else { return "host" }
        let pw = automatic ? store.automaticPassword(for: login)
            : await store.password(for: login, reason: L("Fill in the sign-in for \(login.host)", "Anmeldung für \(login.host) ausfüllen"))
        guard let pw else { return "cancelled" }
        guard BrowserCredentials.matches(page: web.url, login: login),   // the page may have moved while Touch ID was open
              let js = BrowserCredentials.fillScript(host: login.host, user: login.user, password: pw) else { return "host" }
        let answer = try? await web.evaluateJavaScript(js)
        return answer as? String ?? "none"
    }

    /// Lets the person choose an exported CSV and imports it. Returns the sentence to show, nil when they cancel.
    static func pickCSV() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = L("Choose the CSV exported from Chrome or the Passwords app", "CSV wählen, die aus Chrome oder der Passwörter-App exportiert wurde")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return importCSV(url)
    }

    /// Imports an exported CSV into the store. Returns the sentence to show. The file itself is not touched.
    static func importCSV(_ url: URL, store: LoginStore? = nil) -> String {
        let store = store ?? BrowserLogins.store
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return L("The file could not be read.", "Die Datei ließ sich nicht lesen.") }
        let rows = BrowserCredentials.parseCSV(text)
        guard !rows.isEmpty else { return L("No logins found. The CSV needs the columns url, username and password.", "Keine Zugangsdaten gefunden. Die CSV braucht die Spalten url, username und password.") }
        var saved = 0
        for r in rows where store.save(host: r.host, user: r.user, password: r.password) == nil { saved += 1 }
        return L("\(saved) of \(rows.count) logins saved in the keychain. Delete the CSV file now: it holds your passwords in plain text.",
                 "\(saved) von \(rows.count) Zugangsdaten im Schlüsselbund gespeichert. Lösche die CSV-Datei jetzt: Sie enthält deine Passwörter im Klartext.")
    }
}
