// Deploy Center — lets a Claude session work in the built-in browser with the person's sign-ins (`deploys logins request|page|
// click|type`, lib/x-logins.sh). The requests arrive through ClaudeBridge (ClaudeBrowser.swift). The person decides:
//   request  every time: a window names host and session, then Touch ID, then the form is filled in. Never submitted.
//   page     reading: once per host, for 8 hours or until the app quits.
//   handover every time, with Touch ID: a key goes from one page into a password field of another (SecretHandover.swift).
//   click, type   a second approval per host, same time; a click that looks like delete, pay, send or publish is asked each time.
// On the sites the person chose for the automatic sign-in (AutoLogins.swift) none of this is asked, except that last kind of click.
// With "Always allow everything" (Logins, off by default, Touch ID to switch on) no window comes at all, except to type in a missing
// password. Touch ID stays where a password or key leaves the keychain or a page.
// A site without a stored login: a window asks for it once; what a session proposed can be discarded for good.
// A session only ever learns whether it worked and the visible text. No password, cookie or one-time code leaves the app. The
// session's name is what it says about itself, so the windows show it as such. Hosts where a click could deploy or act as the
// person (GitHub, Vercel, Render, Claude, ChatGPT and other hosters) are closed to sessions.

import SwiftUI
import AppKit
import LocalAuthentication
import WebKit

// MARK: - pure helpers (tested)

enum SessionAccess {
    static let grantSeconds: TimeInterval = 8 * 3600
    static let askSeconds: TimeInterval = 300
    static let textLimit = 60_000

    /// Sites a session never gets to, with everything below them.
    static let closed = ["github.com", "vercel.com", "render.com", "claude.ai", "claude.com", "anthropic.com", "chatgpt.com", "openai.com",
                         "gitlab.com", "bitbucket.org", "netlify.com", "cloudflare.com", "railway.com", "fly.io", "heroku.com", "aws.amazon.com",
                         "dash.deno.com", "console.deno.com", "cloud.digitalocean.com", "console.firebase.google.com", "app.koyeb.com", "app.northflank.com"]

    /// The page and its exact host when a session may ask for it at all: https, standard port, no user in the address, not closed.
    /// The one exception is http on a local host (localhost, 127.0.0.1, *.localhost, *.test) that has a test account stored for the
    /// browser (LocalTestSignIn): http to any other host stays refused.
    static func target(_ text: String?, defaults: UserDefaults = .standard) -> (url: URL, host: String)? {
        if let text, let u = URL(string: text), u.scheme?.lowercased() == "https", u.user == nil, u.password == nil, u.port == nil || u.port == 443,
           let h = BrowserCredentials.host(text), !closed.contains(where: { WebPolicy.under(h, $0) }) { return (u, h) }
        return LocalTestSignIn.target(text, defaults: defaults)
    }

    /// Where a site sends people to sign in, when that is a host of its own for many sites.
    static func central(for host: String) -> String? {
        if host != "accounts.google.com", WebPolicy.under(host, "google.com") { return "accounts.google.com" }
        return host == "admin.shopify.com" ? "accounts.shopify.com" : nil
    }
    static func isCentral(_ host: String) -> Bool { ["accounts.google.com", "accounts.shopify.com"].contains(host) }

    /// One central page serves several accounts: the automatic login only counts for an entry of the same account, or of none.
    static func fits(_ login: SavedLogin, account: String) -> Bool {
        !account.contains("@") || login.user.lowercased() == account.lowercased()
    }

    /// The stored logins a session may be offered: on a central page only those of the account it asks for.
    static func usable(_ logins: [SavedLogin], on host: String, account: String) -> [SavedLogin] {
        logins.filter { $0.host == host && (!isCentral(host) || fits($0, account: account)) }
    }

    /// The tab that shows what waits for the person: the session's own tab of this site (also when it stands on a central sign-in
    /// page now, or on another one it was sent to), else its tab for the central page, else any tab on one of the two.
    static func shownTab(_ host: String, own: [String: UUID], pages: [(id: UUID, host: String?)]) -> UUID? {
        let hosts = [host, central(for: host)].compactMap { $0 }
        return hosts.compactMap { own[$0] }.first { id in pages.contains { $0.id == id } }
            ?? hosts.compactMap { h in pages.first { $0.host == h }?.id }.first
    }

    /// Reading a page without a path must not load over a sign-in that is under way on the central page: unless the automatic
    /// sign-in does that one.
    static func signInUnderWay(reload: Bool, current: String?, host: String, automatic: Bool, finished: Bool = false) -> Bool {
        !reload && !automatic && !finished && current != nil && current == central(for: host)
    }

    /// The host's login cookies by name, domain and day of expiry (no values): a new one since the person was asked means the
    /// sign-in is through, also when the tab still shows the sign-in page.
    static func loginKeys(_ cookies: [(name: String, domain: String, expires: Date?)], host: String) -> Set<String> {
        Set(cookies.filter { covers($0.domain, host) && looksLikeLogin($0.name) }
            .map { "\($0.name) \($0.domain) \(Int(($0.expires?.timeIntervalSince1970 ?? 0) / 86_400))" })
    }

    /// How long an open sign-in holds off a restart: long enough to confirm on the phone, short enough for a forgotten tab.
    static let signInHold: TimeInterval = 15 * 60
    static func busyUntil(_ since: [Date], now: Date = Date()) -> Date? {
        since.map { $0.addingTimeInterval(signInHold) }.filter { $0 > now }.max()
    }

    /// Until when a restart should wait, for the app's own question and for `build.sh --install`: a sign-in runs, a window
    /// asks for a login, or a tab waits for the person. nil when none does.
    static func openUntil(signingIn: Bool, asking: Bool, waiting: [Date], now: Date = Date()) -> Date? {
        signingIn || asking ? now.addingTimeInterval(signInHold) : busyUntil(waiting, now: now)
    }

    /// The name a notification gives a site.
    static func siteName(_ host: String) -> String {
        WebPolicy.under(host, "google.com") ? "Google" : WebPolicy.under(host, "shopify.com") ? "Shopify" : host
    }

    /// A visible sign-in form: exactly one password field to be seen in it, and not one to set a new password.
    static let signInFormJS = """
    const signInForm = () => { const p = [...document.querySelectorAll('input[type=password]')].filter(shown);
      return p.some(e => !/new-password|one-time-code/i.test(e.autocomplete || '') && p.filter(o => o.form === e.form).length === 1); };

    """

    /// What one tab of a site showed of the sign-in.
    struct Seen { var onHost = false, onCentral = false, form = false, code = false, passkey = false, challenge = false, link = false }

    /// signed-in | signed-out | needs-person | unknown, from all tabs of the site. `kept`: the browser has a login for the host
    /// (cookie or storage). Where nothing shows it, it is unknown, not signed in.
    static func verdict(_ tabs: [Seen], kept: Bool) -> String {
        if tabs.contains(where: { $0.code || (!$0.form && ($0.passkey || $0.challenge)) }) { return "needs-person" }
        if kept, tabs.contains(where: { $0.onHost && !$0.form && !$0.link }) { return "signed-in" }
        if tabs.contains(where: { $0.form || $0.onCentral }) || !kept && tabs.contains(where: { $0.link }) { return "signed-out" }
        return "unknown"
    }

    /// Is this tab one of the site's? A central sign-in page serves many: only the site's own tab, or one that leads back to it.
    static func belongs(own: Bool, on: String, url: String, host: String) -> Bool {
        if own || on == host { return true }
        return on == central(for: host) && (url.removingPercentEncoding?.removingPercentEncoding ?? url).contains("//" + host)
    }

    /// The addresses whose sign-in state any program on this Mac may ask for: those in the logins list and those with a stored login.
    static func mayCheck(_ host: String, listed: Set<String>, stored: Set<String>) -> Bool { listed.contains(host) || stored.contains(host) }

    /// The stored verdicts without the host's, and without those of the sites that sign in there.
    static func forgetting(_ kept: [String: [String]], _ host: String) -> [String: [String]] {
        kept.filter { $0.key != host && central(for: $0.key) != host }
    }

    /// A passkey note ends with its tab; a refused password stays.
    static func releasing(_ stuck: [String: String], open: (String) -> Bool) -> [String: String] {
        stuck.filter { $0.value != "passkey" || open($0.key) }
    }

    /// What a page shows of a sign-in: a password field, a field for a one-time code, its text.
    static let look = common + signInFormJS + """
    const link = [...document.querySelectorAll('a,button,[role=button]')].some(e => vis(e) && /^(sign ?in|log ?in|anmelden|einloggen)\\b/i.test(norm(e.innerText)));
    return {result: 'ok', url: location.href, text: ((document.body && document.body.innerText) || '').slice(0, 5000),
      password: [...document.querySelectorAll('input[type=password]')].some(shown), code: [...document.querySelectorAll('input[autocomplete=one-time-code]')].some(shown),
      signIn: signInForm(), link};
    """

    /// What a session calls itself, safe to show: one short line without control or direction characters.
    static func name(_ text: String?, empty: String? = nil) -> String {
        let bad = CharacterSet.controlCharacters.union(.illegalCharacters).union(.newlines)
        let t = String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter { !bad.contains($0) && $0.properties.generalCategory != .format }))
            .trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? empty ?? L("no name given", "kein Name angegeben") : String(t.prefix(60))
    }

    private static let sensitive = try! NSRegularExpression(pattern:
        #"\b(delet|remov|destroy|eras|discard|pay|buy|purchas|order|check ?out|subscri|refund|transfer|send|submit|publish|post\b|deploy|releas|go live|reset|revoke|invit|confirm"#
        + #"|redeploy|roll(ed|ing)?[ -]?back|promot|restart|scal(e|ing)|disabl|deactivat|rotat|regenerat|archiv|suspend|restor)"#
        + #"|zurückroll|wiederherstell|deaktivier|neu ?start|lösch|entfern|verwerf|zurücksetz|zahl|kauf|bestell|abonn|erstatt|überweis|send|schick|veröffentlich|posten|live stell|einlad|kündig|widerruf|bestätig"#,
        options: [.caseInsensitive])

    /// Does a button read like delete, pay, send, publish or a change to what runs (rollback, restart, disable)?
    /// By its words only, so not gapless.
    static func isSensitive(_ label: String) -> Bool {
        let t = label.precomposedStringWithCanonicalMapping
        return sensitive.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// The sign-in state of a host, from cookie names and expiry dates alone: a hint, not proof (the site may have ended the session).
    /// connected | expiring (within 3 days) | expired (was connected before) | missing
    /// `inStorage`: the site was found signed in without a cookie (SessionLogins.inStorage).
    static func state(host: String, cookies: [(name: String, domain: String, expires: Date?)], seenBefore: Bool, inStorage: Bool = false,
                      checked: String? = nil, now: Date = Date()) -> String {
        // What a page really showed beats the guess from cookie names.
        if let checked { return checked == "signed-in" ? "connected" : seenBefore ? "expired" : "missing" }
        if inStorage { return "connected" }
        let ends = cookies.filter { covers($0.domain, host) && looksLikeLogin($0.name) }.map { $0.expires ?? .distantFuture }
        guard let end = ends.max(), end > now else { return seenBefore ? "expired" : "missing" }
        return end.timeIntervalSince(now) > 3 * 86_400 ? "connected" : "expiring"
    }

    /// The login cookies of a host, by name, domain and day of expiry: it changes with a new sign-in. No values.
    static func fingerprint(_ host: String, _ cookies: [(name: String, domain: String, expires: Date?)]) -> String {
        cookies.filter { covers($0.domain, host) && looksLikeLogin($0.name) }
            .map { "\($0.name) \($0.domain) \($0.expires.map { Int($0.timeIntervalSince1970 / 86_400) } ?? 0)" }.sorted().joined(separator: "\n")
    }

    /// The last real look at a host (signed-in | signed-out | needs-person), while its login cookies are still those of then.
    static func checked(_ kept: [String: [String]], _ host: String, _ cookies: [(name: String, domain: String, expires: Date?)]) -> String? {
        kept[host].flatMap { $0.count == 2 && $0[1] == fingerprint(host, cookies) ? $0[0] : nil }
    }

    /// A sign-in page that asks for a passkey or security key, which this browser cannot give.
    static func wantsPasskey(url: String, text: String) -> Bool {
        guard url.range(of: "sign.?in|log.?in|challenge|auth", options: [.regularExpression, .caseInsensitive]) != nil else { return false }
        return url.contains("/challenge/pk")
            || text.range(of: "(use|verwende|nutze)[^.\n]{0,40}(passkey|security key|hauptschlüssel|sicherheitsschlüssel)|(passkey|hauptschlüssel) (to confirm|verwenden)",
                          options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let passkeyTodo = (en: "This page wants a passkey, which this browser cannot give. Click “Try another way” and confirm by phone or code.",
                              de: "Diese Seite will einen Passkey, den kann dieser Browser nicht. Klick auf „Andere Option wählen“ und bestätige per Handy oder Code.")


    static func covers(_ domain: String, _ host: String) -> Bool {
        let d = domain.lowercased()
        return d.hasPrefix(".") ? WebPolicy.under(host, String(d.dropFirst())) : host == d
    }

    /// Cookies a signed-out visitor gets too (CSRF tokens, sign-in round trips) do not count.
    static func looksLikeLogin(_ name: String) -> Bool {
        name.range(of: "sess|auth|token|sid|login|logged", options: [.regularExpression, .caseInsensitive]) != nil
            && name.range(of: "csrf|xsrf|callback|pkce|state|nonce|verifier", options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// Apps whose sign-in got worse since the last look: the reason to show the overview again.
    static func newlyBad(old: [String: String], new: [String: String]) -> Bool {
        let rank = ["connected": 2, "expiring": 1]
        return new.contains { id, s in old[id].map { (rank[$0] ?? 0) > (rank[s] ?? 0) } ?? false }
    }

    // MARK: scripts. They run in a content world of their own (the page cannot change their functions), values come as arguments.

    static let common = """
    // https on the standard port; or http (any port) on a local host, which Swift only passes for a registered test account.
    const local = /^(localhost|127\\.0\\.0\\.1|[a-z0-9.-]+\\.(localhost|test))$/.test(host);
    if (!((location.protocol === 'https:' && location.port === '') || (local && location.protocol === 'http:')) || location.hostname.toLowerCase() !== host) return {result: 'host'};
    const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; };
    // A password field for the browser's own autofill, there but not to be seen, is not a form to fill in.
    const shown = e => vis(e) && e.getBoundingClientRect().width > 8 && !e.closest('[aria-hidden=true]') && (!e.checkVisibility || e.checkVisibility({opacityProperty: true}));
    const norm = s => String(s || '').replace(/\\s+/g, ' ').trim();
    const same = (a, b) => norm(a).toLowerCase() === norm(b).toLowerCase();
    const inputs = [...document.querySelectorAll('input,textarea')].filter(e => !e.disabled && !e.readOnly && vis(e)
      && (e.tagName === 'TEXTAREA' || /^(text|email|tel|search|url|number|date|)$/.test(e.type)));
    const names = e => [e.getAttribute('aria-label'), ...[...(e.labels || [])].map(l => l.innerText), e.placeholder, e.name, e.id].map(norm).filter(Boolean);
    const closed = e => /one-time-code|^cc-|password/i.test(e.autocomplete || '')
      || names(e).some(n => /otp|one.?time|2fa|mfa|totp|passcode|passwor|kennwort|\\bpin\\b|\\bcode\\b|verif|cvc|cvv|iban|card.?number|kartennummer/i.test(n));
    const secret = () => document.querySelector('input[type=password]') !== null;

    """

    /// The visible text of the page, the names of its fields (never their values) and of its buttons without a text (icons, switches),
    /// also those in web components: `innerText` has neither.
    static let read = common + signInFormJS + """
    const deep = root => [...root.querySelectorAll('*')].flatMap(e => [e, ...(e.shadowRoot ? deep(e.shadowRoot) : [])]);
    const icons = deep(document).filter(e => e.matches('button,summary,[role=button],[role=switch]') && vis(e) && !norm(e.innerText))
      .map(e => norm(e.getAttribute('aria-label') || e.title)).filter(n => n && n.length <= 80);
    return {result: 'ok', url: location.href, title: document.title, text: (document.body && document.body.innerText) || '',
      fields: inputs.filter(e => !closed(e)).map(e => names(e)[0] || '').filter(Boolean).slice(0, 100),
      buttons: [...new Set(icons)].slice(0, 100), signIn: signInForm()};
    """

    /// Finds the one element with that text (with `row`: the one whose own row also has that text as a line); clicks it only when `expected` is what was found (and approved) before.
    static let click = common + """
    if (secret()) return {result: 'password-page'};
    const words = e => [e.innerText, e.tagName === 'INPUT' ? e.value : '', e.getAttribute('aria-label'), e.title].map(norm).filter(Boolean);
    const all = [...document.querySelectorAll('a,button,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[role=switch],'
      + '[role=option],input[type=submit],input[type=button],input[type=checkbox],input[type=radio]')].filter(e => !e.disabled && vis(e))
      .map(e => ({e, w: [...words(e), ...(e.tagName === 'INPUT' ? names(e) : [])]})).filter(x => x.w.some(w => same(w, wanted)));
    const every = all.filter(x => !all.some(y => y !== x && x.e.contains(y.e)));
    // A row is the largest part of the page around an element that holds no other element of that name.
    const around = x => { let r = x.e; while (r.parentElement && !every.some(y => y !== x && r.parentElement.contains(y.e))) r = r.parentElement; return r; };
    const hits = row === '' ? every : every.filter(x => (around(x).innerText || '').split('\\n').some(l => same(l, row)));
    if (hits.length !== 1) return {result: hits.length ? 'several' : 'not-found'};
    const e = hits[0].e, label = [...new Set(hits[0].w)].join(' · ') + (e.href ? ' → ' + e.href.split(/[?#]/)[0] : '') + (row === '' ? '' : ' (' + norm(row) + ')');
    if (expected === '') return {result: 'found', label};
    if (label !== expected) return {result: 'changed'};
    e.click();
    return {result: 'ok'};
    """

    /// Types into the one field with that name; password, code and card fields are refused. Never submits.
    static let type = common + """
    if (secret()) return {result: 'password-page'};
    const hits = inputs.filter(e => names(e).some(n => same(n, wanted)));
    if (hits.length !== 1) return {result: hits.length ? 'several' : 'not-found'};
    const e = hits[0];
    if (closed(e)) return {result: 'closed-field'};
    const proto = e.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(e, text);
    e.dispatchEvent(new Event('input', {bubbles: true})); e.dispatchEvent(new Event('change', {bubbles: true}));
    return {result: 'ok'};
    """

    static let hasForm = "return document.querySelector('input[type=password],input[type=email],input[type=text]') !== null"

    /// The words for a result a session gets back.
    static func explain(_ result: String) -> String {
        switch result {
        case "denied": return "the person said no"
        case "discarded": return "the person does not want this site here; do not ask again"
        case "unknown": return "Deploy Center cannot tell whether this site is signed in; read it: deploys logins page <id>"
        case "not-listed": return "only sites in the logins list or with a stored login can be checked"
        case "needs-person": return "the page needs the person (second factor, CAPTCHA or a refused password); it is open in Deploy Center"
        case "signed-out": return "signed out: this site signs in on a central page (Google, Shopify) and no automatic sign-in fits; ask for it: deploys logins request <id>"
        case "no-login": return "no login stored for this host; the person can add one in Deploy Center (Logins)"
        case "timed-out": return "nobody answered in time"
        case "no-form": return "no login form on that page (already signed in, or the form is at another path)"
        case "host": return "the page is on another host now; nothing was read or done there"
        case "no-page": return "open the page first: deploys logins page <id>"
        case "password-page": return "there is a password field on this page: only the person acts here"
        case "closed-field": return "password, code and card fields stay with the person"
        case "several": return "several elements have that text; nothing was done"
        case "not-found": return "no visible element has exactly that text"
        case "changed": return "the page changed in the meantime; nothing was clicked"
        case "refused": return "only https pages of your own apps; GitHub, hosters, Claude and ChatGPT are closed to sessions"
        default: return "the page could not be read"
        }
    }
}

/// What the person allowed for good ("read|host", "act|host", or `everything`). Only in the app's own protected keychain: a settings file could be
/// written by the very session that asks. Without that keychain nothing is kept and the person is asked again.
enum SessionAlways {
    static let everything = "everything"
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Deploy Center session access", kSecUseDataProtectionKeychain as String: true]
    }
    static func all() -> Set<String> {
        var out: CFTypeRef?
        let q = base.merging([kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return [] }
        return Set((out as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String })
    }
    static func add(_ key: String) -> Bool {
        let s = SecItemAdd(base.merging([kSecAttrAccount as String: key, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil)
        return s == errSecSuccess || s == errSecDuplicateItem
    }
    static func clear() { SecItemDelete(base as CFDictionary) }
}

// MARK: - asking the person

struct SessionAsk: Identifiable {
    /// store: no login yet, the person types it; `proposed` when the site itself came from the session.
    enum Kind: Equatable { case signIn, read, act, click(String), store(proposed: Bool), handover(SecretHandover.Plan) }
    enum Answer { case yes(SavedLogin?), no, timeout }
    let id = UUID()
    /// When `deploys` began to wait; it gives up 12 minutes later, whatever else is in front.
    let queuedAt = Date()
    let kind: Kind
    let host: String
    let session: String
    var logins: [SavedLogin] = []
    /// The account kept for this service (`deploys logins account`), so the person sees which one is meant.
    var account = ""
    var isStore: Bool { if case .store = kind { return true } else { return false } }
    /// Never for a bank or a mailbox, and never for a single click or a key.
    var canBeAlways: Bool { (kind == .read || kind == .act) && !AutoLogins.isDelicate(host) }
    /// The answer without a window under "Always allow everything"; nil: only the person can (type in a password, or say which of several logins is meant).
    var answerForAll: Answer? {
        if isStore { return nil }
        if let match = logins.first(where: { $0.user.lowercased() == account.lowercased() }) { return .yes(match) }
        return logins.count > 1 && !account.isEmpty ? nil : .yes(logins.first)
    }
    /// Typing or looking up a password takes longer than a yes; `deploys` waits 12 minutes.
    var seconds: TimeInterval {
        switch kind {
        case .store, .signIn, .handover: return 600
        default: return SessionAccess.askSeconds
        }
    }
}

extension NSWindow {
    /// SwiftUI content that never sets the window's size or its limits. By default the hosting view does both while AppKit lays
    /// the window out, and AppKit ends the app over it (_postWindowNeedsUpdateConstraints, crashes of 23.12.2026).
    func setFixedHosting<V: View>(_ view: NSHostingView<V>, min: NSSize) {
        view.sizingOptions = []
        contentView = view
        contentMinSize = min
    }
}

/// One question at a time in a small window. No default key: a Return typed elsewhere must not approve anything.
@MainActor final class SessionAsks: ObservableObject {
    static let shared = SessionAsks()
    @Published private(set) var queue: [SessionAsk] = [] { didSet { SessionLogins.shared.noteOpenSignIns() } }
    private var waiting: [UUID: CheckedContinuation<SessionAsk.Answer, Never>] = [:]
    private var window: NSWindow?

    func ask(_ a: SessionAsk) async -> SessionAsk.Answer {
        if SessionLogins.shared.allowsAll, let yes = a.answerForAll { return yes }
        return await withCheckedContinuation { c in
            waiting[a.id] = c
            queue.append(a)
            if queue.count == 1 { startClock(a) }
            if window == nil {
                NotifyRouter.shared.onAsk = { [weak self] in self?.bringUp() }
                let w = NSWindow()
                w.setFixedHosting(NSHostingView(rootView: SessionAskView()), min: .zero)
                w.styleMask = [.titled]; w.title = "Deploy Center"; w.level = .statusBar; w.isReleasedWhenClosed = false
                // On whatever desktop the person is, over a full-screen app too, and not gone with "Hide".
                w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; w.canHide = false
                window = w
            }
            front()
            NSApp.requestUserAttention(.criticalRequest)
            remind(a)
        }
    }

    /// In the middle of the screen the mouse is on. The window does not take the keyboard from the app the person types in.
    func front() {
        guard let w = window, let a = queue.first else { return }
        // Measured apart from the window, so the shown view never has to resize it (see setFixedHosting); room for one error line.
        let size = NSHostingController(rootView: SessionAskForm(ask: a, total: queue.count)).sizeThatFits(in: NSSize(width: 440, height: 2_000))
        w.setContentSize(NSSize(width: 440, height: size.height + (a.isStore ? 40 : 0)))
        if let s = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
            w.setFrameOrigin(NSPoint(x: s.midX - w.frame.width / 2, y: s.midY - w.frame.height / 2))
        }
        w.orderFrontRegardless()
    }

    /// The person clicked the notification: the window, with the app.
    func bringUp() { front(); NSApp.activate(ignoringOtherApps: true) }

    /// The time to answer runs from the moment a question is in front, never past the 12 minutes `deploys` waits.
    private var clocked: Set<UUID> = []
    private func startClock(_ a: SessionAsk) {
        guard clocked.insert(a.id).inserted else { return }
        let left = max(1, min(a.seconds, 720 - Date().timeIntervalSince(a.queuedAt)))
        Task { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)); self.answer(a.id, .timeout) }
    }

    /// A notification now and once a minute until it is answered or times out.
    private func remind(_ a: SessionAsk) {
        Task {
            while waiting[a.id] != nil {
                let what = a.isStore ? L("add the login", "Zugang hinterlegen") : a.kind == .signIn ? L("confirm the sign-in", "Anmeldung bestätigen") : L("answer a session", "einer Session antworten")
                let site = Demo.mask(SessionAccess.siteName(a.host))
                Notify.sessionAsk(L("\(site) needs you for a moment", "\(site) braucht dich kurz"), what)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    /// "Always allow everything" was switched on: what already waits goes through too.
    func answerAll() { for a in queue { if let yes = a.answerForAll { answer(a.id, yes) } } }

    func answer(_ id: UUID, _ a: SessionAsk.Answer) {
        guard let c = waiting.removeValue(forKey: id) else { return }
        queue.removeAll { $0.id == id }
        clocked.remove(id)
        if let next = queue.first { startClock(next) }
        if queue.isEmpty { window?.close(); window = nil; Notify.remove(NotifyRouter.askCategory) } else { front() }
        c.resume(returning: a)
    }
}

/// The sign-ins that wait for the person, each a button to its tab (menu bar and Logins overview).
struct WaitingLogins: View {
    @ObservedObject var logins = SessionLogins.shared
    var body: some View {
        ForEach(logins.waiting.keys.sorted(), id: \.self) { host in
            Button(L("\(Demo.mask(SessionAccess.siteName(host))) needs you: show", "\(Demo.mask(SessionAccess.siteName(host))) braucht dich: zeigen")) { logins.show(host) }
        }
    }
}

struct SessionAskView: View {
    @ObservedObject var asks = SessionAsks.shared
    var body: some View { if let a = asks.queue.first { SessionAskForm(ask: a, total: asks.queue.count).id(a.id) } }
}

struct SessionAskForm: View {
    let ask: SessionAsk
    /// Questions waiting in all, this one included.
    var total = 1
    @State private var login: SavedLogin?
    @State private var user = ""
    @State private var password = ""
    @State private var automatic = false
    @State private var error: String?
    /// The login is in the keychain, but signing in by itself could not be switched on: the window stays and says so.
    @State private var storedWithoutAutomatic: SavedLogin?
    @State private var readingProton = false

    private var isStore: Bool { ask.isStore }

    private var place: String { if case .handover(let p) = ask.kind { return p.route } else { return ask.host } }

    private var title: String {
        switch ask.kind {
        case .signIn: return L("A session asks to sign in", "Eine Session möchte sich anmelden")
        case .read: return L("A session wants to read pages", "Eine Session möchte Seiten lesen")
        case .act: return L("A session wants to click and type", "Eine Session möchte klicken und tippen")
        case .click: return L("A session wants to click this", "Eine Session möchte das anklicken")
        case .store: return L("A session needs a login for this site", "Eine Session braucht einen Zugang für diese Seite")
        case .handover: return L("A session asks to hand over a key", "Eine Session möchte einen Schlüssel übergeben lassen")
        }
    }
    private var detail: String {
        switch ask.kind {
        case .signIn: return L("Deploy Center fills in the login after Touch ID. You press the sign-in button yourself. The session never sees the password.",
                               "Deploy Center füllt die Zugangsdaten nach Touch ID aus. Den Anmelde-Knopf drückst du selbst. Die Session sieht das Passwort nie.")
        case .read: return L("For 8 hours or until Deploy Center quits, sessions on this Mac may open pages of this host with your sign-in and read their text.",
                             "8 Stunden lang oder bis Deploy Center beendet wird, dürfen Sessions auf diesem Mac Seiten dieses Hosts mit deiner Anmeldung öffnen und ihren Text lesen.")
        case .act: return L("For 8 hours or until Deploy Center quits. Never in password or code fields. Delete, pay, send and publish are asked each time, recognised by the button's words.",
                            "8 Stunden lang oder bis Deploy Center beendet wird. Nie in Passwort- oder Codefelder. Löschen, Bezahlen, Senden und Veröffentlichen wird jedes Mal gefragt, erkannt am Text des Knopfs.")
        case .store(let proposed):
            return (proposed ? L("Proposed by a session: check the address. ", "Von einer Session vorgeschlagen: prüfe die Adresse. ") : "")
                + L("The login goes into the keychain; the session never sees it.", "Der Zugang kommt in den Schlüsselbund; die Session sieht ihn nie.")
        case .click(let label): return "„" + String(label.prefix(300)) + "“"
        case .handover(let p):
            return L("Check both addresses: whoever runs the second page gets the key. After Touch ID, Deploy Center presses “\(p.show)” on the first page, puts the key into the field “\(p.field)” on the second one and presses “\(p.save)”. The session never sees the key.",
                     "Prüfe beide Adressen: Wem die zweite Seite gehört, der bekommt den Schlüssel. Nach Touch ID drückt Deploy Center auf der ersten Seite „\(p.show)“, trägt den Schlüssel auf der zweiten ins Feld „\(p.field)“ ein und drückt „\(p.save)“. Die Session sieht den Schlüssel nie.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "person.badge.key.fill").font(.title2.bold()).foregroundStyle(Color.accentColor)
                .fixedSize(horizontal: false, vertical: true)
            if total > 1 {
                Text(L("1 of \(total) – the others wait behind this one", "1 von \(total) – die anderen warten hinter dieser")).font(.callout.bold()).foregroundStyle(.secondary)
            }
            Text(verbatim: place).font(.title3.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !ask.account.isEmpty { Text(L("Account: ", "Konto: ") + Demo.mask(ask.account)).font(.body.bold()).textSelection(.enabled) }
            Text(L("Session (its own words, not checked): ", "Session (eigene Angabe, nicht geprüft): ") + ask.session).font(.callout).fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ask.logins.count > 1 {
                Picker(L("Login", "Zugang"), selection: $login) { ForEach(ask.logins) { Text(Demo.mask($0.user)).tag(Optional($0)) } }
            }
            if isStore {
                TextField(L("User name or email (empty: the site asks for a password alone)", "Benutzername oder E-Mail (leer: die Seite fragt nur nach einem Passwort)"), text: $user).textFieldStyle(.roundedBorder)
                SecureField(L("Password", "Passwort"), text: $password).textFieldStyle(.roundedBorder)
                Toggle(L("Sign in here by itself from now on; sessions may work here without asking", "Hier künftig selbst anmelden; Sessions dürfen hier ohne Rückfrage arbeiten"), isOn: $automatic)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Two lines at most: the window does not grow (setFixedHosting), the buttons must stay in it.
            if let error, isStore { Text(error).font(.callout).foregroundStyle(Color.warningText).lineLimit(2).help(error) }
            HStack {
                Spacer()
                if let saved = storedWithoutAutomatic {
                    // Nothing left to discard: the login is stored.
                    Button(L("Continue without automatic", "Ohne Automatik weiter")) { SessionAsks.shared.answer(ask.id, .yes(saved)) }
                } else {
                    Button(ask.kind == .store(proposed: true) ? L("Discard", "Verwerfen") : L("Deny", "Ablehnen")) { SessionAsks.shared.answer(ask.id, .no) }.keyboardShortcut(.cancelAction)
                }
                if isStore {
                    if storedWithoutAutomatic == nil {
                        Button(L("From Proton Pass", "Aus Proton Pass")) { Task { await fromProton() } }.disabled(readingProton)
                    }
                    Button(L("Store login", "Zugang hinterlegen")) { Task { await store() } }.disabled(password.isEmpty || readingProton)
                } else {
                    if ask.canBeAlways {
                        Button(L("Always allow", "Immer erlauben")) { Task { error = await SessionLogins.shared.allowAlways(ask) } }
                            .help(L("After Touch ID, on this site only, also after a restart. End it in Logins with “End session access”.",
                                    "Nach Touch ID, nur auf dieser Seite, auch nach einem Neustart. Beenden unter Anmeldungen mit „Session-Zugriff beenden“."))
                    }
                    Button(ask.kind == .signIn ? L("Fill in", "Ausfüllen") : L("Allow", "Erlauben")) { SessionAsks.shared.answer(ask.id, .yes(login)) }
                }
            }
            if !isStore {
                Button { Task { error = await SessionLogins.shared.allowEverything(ask, login) } } label: {
                    Text(L("Always allow everything", "Immer alles erlauben")).frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                // An error takes the place of the note, so the window need not grow.
                Text(error ?? L("After Touch ID this window does not come again: on any site, banks included, also for delete, pay, send and publish. Switch it off in Logins.",
                                "Nach Touch ID kommt dieses Fenster nicht mehr: auf keiner Seite, auch nicht bei Banken, Löschen, Bezahlen, Senden und Veröffentlichen. Ausschalten unter Anmeldungen."))
                    .font(.caption).foregroundStyle(error == nil ? Color.secondary : Color.warningText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(width: 440)
        .onAppear {
            login = ask.logins.first { $0.user == ask.account } ?? ask.logins.first
            if isStore, ask.account.contains("@") { user = ask.account }
            // Proposed only to someone who uses the automatic sign-in, never for a bank or a mailbox, and never in place of
            // another account that signs in there by itself.
            let auto = BrowserLogins.store.automatic()
            automatic = isStore && !AutoLogins.isDelicate(ask.host) && !auto.isEmpty && !auto.contains { $0.host == ask.host }
        }
    }

    /// Only this site's login (of the account asked for, else of the user name typed), straight into the keychain.
    private func fromProton() async {
        readingProton = true; defer { readingProton = false }
        error = L("Sign in to Proton in the browser.", "Melde dich im Browser bei Proton an.")
        let want = ask.account.contains("@") ? ask.account : user
        let (rows, note) = await ProtonPass.fetch(hosts: [ask.host], account: want)
        // Discarded or timed out meanwhile: nothing is stored.
        guard SessionAsks.shared.queue.contains(where: { $0.id == ask.id }) else { return }
        guard let rows else { error = note; return }
        // At once: a failed sign-out must not vanish with the window or with a later error.
        if !note.isEmpty { Notify.post("Proton Pass", note) }
        let (row, why) = ProtonPass.pick(rows, host: ask.host, account: want)
        guard let row else { error = why + (note.isEmpty ? "" : " " + note); return }
        // A stored login is replaced only when the person says so: the fields are filled, "Store login" replaces.
        if BrowserLogins.store.list().contains(where: { $0.host == ask.host && $0.user.lowercased() == row.user.lowercased() }) {
            user = row.user; password = row.password
            error = L("Stored already. “Store login” replaces it.", "Schon gespeichert. „Zugang hinterlegen“ ersetzt ihn.")
            return
        }
        await store(SavedLogin(host: ask.host, user: row.user), row.password)
    }

    private func store() async {
        await store(SavedLogin(host: ask.host, user: user.isEmpty ? SavedLogin.passwordOnly : user), password)
    }

    private func store(_ new: SavedLogin, _ password: String) async {
        let logins = BrowserLogins.store
        error = logins.save(host: new.host, user: new.user, password: password)
        guard error == nil else { return }
        if automatic {
            let rest = logins.automatic().filter { $0.host != new.host }
            if let why = await logins.setAutomatic(rest + [new], reason: L("Let Deploy Center sign in by itself on \(new.host)", "Deploy Center auf \(new.host) selbst anmelden lassen")) {
                automatic = false
                storedWithoutAutomatic = new
                error = L("Login stored, but it does not sign in by itself: ", "Zugang gespeichert, aber ohne selbst anzumelden: ") + why
                return
            }
        }
        self.password = ""
        SessionAsks.shared.answer(ask.id, .yes(new))
    }
}

// MARK: - the requests

@MainActor final class SessionLogins: ObservableObject {
    static let shared = SessionLogins()
    /// "read|host" or "act|host" → until when. Only in memory: gone when the app quits.
    @Published private(set) var grants: [String: Date] = [:]
    private var tabs: [String: UUID] = [:]
    /// When a session last used the tab of a host (any `login-…` command counts).
    private var lastUse: [String: Date] = [:]
    private var sweeper: Task<Void, Never>?
    /// A tab of its own with its own web process (50 to 400 MB): closed after this long without a command.
    static let tabIdle: TimeInterval = 15 * 60
    /// Automatic hosts where only the person gets further (AutoLogins.todo): not tried again by itself.
    @Published private(set) var stuck: [String: String] = [:]
    private var signingIn: [String: Task<String, Never>] = [:] { didSet { noteOpenSignIns() } }
    /// The central host's login cookies when the person was last asked to sign in there.
    private var atAsk: [String: Set<String>] = [:]
    /// Sites whose tab waits for the person (second factor, a confirmation, a button to press), and the address it waited at.
    @Published private(set) var waiting: [String: String] = [:] { didSet { noteOpenSignIns() } }
    private var waitingSince: [String: Date] = [:]
    private var watcher: Task<Void, Never>?
    /// Hosts found signed in without a cookie, and when. Counts for a day, then the page is looked at again.
    private var storageSeen: [String: Date] = [:]

    static var checkedKept: [String: [String]] { UserDefaults.standard.dictionary(forKey: "loginsChecked") as? [String: [String]] ?? [:] }

    /// Keeps what a page showed; nil: forget it, the guess counts again.
    private func keep(_ verdict: String?, _ host: String) async {
        var all = Self.checkedKept
        all[host] = if let verdict { [verdict, SessionAccess.fingerprint(host, await Self.cookies())] } else { nil }
        UserDefaults.standard.set(all, forKey: "loginsChecked")
    }

    func inStorage(_ host: String) -> Bool { storageSeen[host].map { $0 > Date().addingTimeInterval(-86_400) } ?? false }

    private func lookInStorage(_ host: String, _ web: WKWebView) async -> Bool {
        let yes = (try? await web.callAsyncJavaScript(AutoLogins.inStorage, arguments: [:], in: nil, contentWorld: .defaultClient)) as? Bool ?? false
        storageSeen[host] = yes ? Date() : nil
        return yes
    }

    @Published private(set) var always = SessionAlways.all()
    func revoke() { grants = [:]; SessionAlways.clear(); always = SessionAlways.all() }
    private static func key(_ kind: SessionAsk.Kind, _ host: String) -> String { (kind == .read ? "read|" : "act|") + host }

    var allowsAll: Bool { always.contains(SessionAlways.everything) }

    /// Switches "Always allow everything" on after Touch ID. Off is `revoke`. Returns an error text, or nil.
    /// `shown`: the question it was switched on in, answered with the login picked there.
    func allowEverything(_ shown: SessionAsk? = nil, _ login: SavedLogin? = nil) async -> String? {
        guard (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("always allow sessions everything, on every site", "Sessions auf jeder Seite immer alles erlauben"))) == true
        else { return L("Cancelled.", "Abgebrochen.") }
        guard SessionAlways.add(SessionAlways.everything) else { return L("This could not be kept in the keychain.", "Das ließ sich nicht im Schlüsselbund merken.") }
        always = SessionAlways.all()
        if let shown { SessionAsks.shared.answer(shown.id, .yes(login)) }
        SessionAsks.shared.answerAll()
        return nil
    }

    /// Keeps the answer for this site after Touch ID and lets the waiting session go on. Returns an error text, or nil.
    func allowAlways(_ a: SessionAsk) async -> String? {
        guard a.canBeAlways else { return SessionAccess.explain("refused") }
        let reason = a.kind == .read ? L("always let sessions read \(a.host)", "Sessions \(a.host) immer lesen lassen")
            : L("always let sessions click and type on \(a.host)", "Sessions auf \(a.host) immer klicken und tippen lassen")
        guard (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else { return L("Cancelled.", "Abgebrochen.") }
        guard SessionAlways.add(Self.key(a.kind, a.host)) else { return L("This could not be kept. “Allow” works for 8 hours.", "Das ließ sich nicht merken. „Erlauben“ gilt 8 Stunden.") }
        always = SessionAlways.all()
        SessionAsks.shared.answer(a.id, .yes(nil))
        return nil
    }

    /// The answer to a `login-…` request; nil for anything else.
    func handle(_ req: [String: Any]) async -> [String: Any]? {
        guard let cmd = req["cmd"] as? String, cmd.hasPrefix("login-") else { return nil }
        if cmd == "login-handover" { return await handover(req) }
        if cmd == "login-stored" { return await stored(req["entries"] as? [[String: Any]] ?? []) }
        guard let (url, host) = SessionAccess.target(req["url"] as? String) else { return Self.result("refused") }
        lastUse[host] = Date()
        stuck = SessionAccess.releasing(stuck) { shownTab($0) != nil }
        let session = SessionAccess.name(req["session"] as? String)
        var answer: [String: Any]
        let account = SessionAccess.name(req["account"] as? String, empty: "")
        switch cmd {
        case "login-request": answer = Self.result(await request(url, SessionAccess.central(for: host) ?? host, session, proposed: req["proposed"] as? Bool ?? false,
                                                                  account: account))
        case "login-page":
            answer = await page(url, host, session, reload: req["reload"] as? Bool ?? false, account: account)
            if answer["result"] as? String == "ok" {
                // Only a site with a central sign-in page surely leaves for it when signed out.
                // Without a form the page proves nothing either way: what was stored is dropped.
                await keep(answer["signInForm"] as? Bool == true ? "signed-out" : nil, host)
            }
        case "login-show":
            guard show(host) else { return Self.result("no-page") }
            // A notification only while the tab really asks for something.
            if let t = shownTab(host), let on = BrowserCredentials.host(t.web.url?.absoluteString ?? "") {
                let asks = await asks(on, t.web) == true
                if SessionAccess.isCentral(on) || asks { needsPerson(host) }
            }
            return Self.result("ok")
        // Only says whether the site is signed in: nothing of the page, no question, not logged (it is polled).
        case "login-check":
            guard await mayCheck(host) else { return Self.result("not-listed") }
            var checked = Self.result(await check(url, host))
            passkeyHint(&checked, host)
            return checked
        case "login-click": answer = Self.result(await click(req["text"] as? String ?? "", row: req["field"] as? String ?? "", host, session))
        case "login-type": answer = Self.result(await type(req["text"] as? String ?? "", into: req["field"] as? String ?? "", host, session))
        default: return ["ok": false, "error": "unknown command"]
        }
        lastUse[host] = Date()
        if let r = answer["result"] as? String, ["signed-in", "signed-out", "needs-person"].contains(r) { await keep(r, host) }
        passkeyHint(&answer, host)
        AutoLogins.log(host, "\(cmd.dropFirst(6)): \(answer["result"] as? String ?? "failed")", session: session)
        return answer
    }

    private func passkeyHint(_ answer: inout [String: Any], _ host: String) {
        guard answer["result"] as? String == "needs-person", stuck[host] == "passkey" || SessionAccess.central(for: host).map({ stuck[$0] }) == "passkey" else { return }
        answer["error"] = SessionAccess.passkeyTodo.en
    }

    /// Hosts of the logins list, read again only for a host it does not have yet.
    private var listed: Set<String> = []
    private func mayCheck(_ host: String) async -> Bool {
        let stored = Set(BrowserLogins.store.list().map(\.host))
        if SessionAccess.mayCheck(host, listed: listed, stored: stored) { return true }
        let entries = LoginEntry.parse(try? await Tool.run(["logins", "list", "--json"], timeout: 60)) ?? []
        // A site a session proposed counts only once the person stored its login.
        listed = Set(entries.filter { $0.proposed != true }.compactMap { SessionAccess.target($0.url)?.host })
        return SessionAccess.mayCheck(host, listed: listed, stored: stored)
    }

    private static func result(_ r: String) -> [String: Any] {
        ["ok", "filled", "filled-user", "signed-in"].contains(r) ? ["ok": true, "result": r] : ["ok": false, "result": r, "error": SessionAccess.explain(r)]
    }

    /// Yes or no per entry, and the sign-in state of this browser. Never a user name or a value.
    private func stored(_ entries: [[String: Any]]) async -> [String: Any] {
        let hosts = Set(BrowserLogins.store.list().map(\.host)), cookies = await Self.cookies(), seen = LoginsOverview.seen
        var have: [String: Bool] = [:], state: [String: String] = [:], checked: [String: String] = [:]
        let kept = Self.checkedKept
        for e in entries {
            guard let id = e["id"] as? String, let (_, h) = SessionAccess.target(e["url"] as? String) else { continue }
            have[id] = hosts.contains(h) || SessionAccess.central(for: h).map(hosts.contains) == true
            checked[id] = SessionAccess.checked(kept, h, cookies)
            state[id] = SessionAccess.state(host: h, cookies: cookies, seenBefore: seen.contains(h), inStorage: inStorage(h), checked: checked[id])
        }
        return ["ok": true, "stored": have, "browser": state, "checked": checked]
    }

    /// Names, domains and expiry dates of the browser's own store; the values stay where they are.
    static func cookies() async -> [(name: String, domain: String, expires: Date?)] {
        await AppBrowser.store.loadedCookies().map { ($0.name, $0.domain, $0.expiresDate) }
    }

    private func granted(_ kind: SessionAsk.Kind, _ host: String, _ session: String) async -> String? {
        // A central sign-in page can also grant access to the whole account: there every session asks, automatic or not.
        if Self.isAutomatic(host), !SessionAccess.isCentral(host) { return nil }
        let key = Self.key(kind, host)
        if allowsAll || always.contains(key) { return nil }
        if let until = grants[key], until > Date() { return nil }
        switch await SessionAsks.shared.ask(SessionAsk(kind: kind, host: host, session: session)) {
        case .yes: grants[key] = Date().addingTimeInterval(SessionAccess.grantSeconds); return nil
        case .no: return "denied"
        case .timeout: return "timed-out"
        }
    }

    // MARK: waiting for the person

    /// Read by build.sh --install, which waits until that time; the hosts are opened again after a restart.
    func noteOpenSignIns() {
        waitingSince = waitingSince.filter { waiting[$0.key] != nil }
        for h in waiting.keys where waitingSince[h] == nil { waitingSince[h] = Date() }
        let file = AppDirs.support.appendingPathComponent("signin-open")
        if let until = openUntil {
            try? FileManager.default.createDirectory(at: AppDirs.support, withIntermediateDirectories: true)
            try? "\(Int(until.timeIntervalSince1970))\n".write(to: file, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        UserDefaults.standard.set(waitingSince.mapValues(\.timeIntervalSince1970), forKey: "loginsOpen")
    }

    /// A sign-in runs, a window asks for a login, or a tab has waited for the person for less than `signInHold`.
    var signInOpen: Bool { openUntil != nil }
    private var openUntil: Date? {
        SessionAccess.openUntil(signingIn: !signingIn.isEmpty, asking: SessionAsks.shared.queue.contains { $0.isStore || $0.kind == .signIn },
                                waiting: Array(waitingSince.values))
    }

    /// Quitting or restarting would close the tab the person is confirming in; true when the app may go.
    func confirmQuit(restart: Bool) -> Bool {
        guard signInOpen else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("A sign-in is still open", "Eine Anmeldung ist noch offen")
        a.informativeText = L("Its tab closes and you start over.", "Ihr Tab wird geschlossen und du beginnst von vorn.")
        a.addButton(withTitle: L("Keep running", "Weiterlaufen lassen"))
        a.addButton(withTitle: restart ? L("Restart anyway", "Trotzdem neu starten") : L("Quit anyway", "Trotzdem beenden"))
        return a.runModal() == .alertSecondButtonReturn
    }

    /// After a restart: the sites whose sign-in was open a short while ago, on their front page again.
    func reopenSignIns() {
        let kept = UserDefaults.standard.dictionary(forKey: "loginsOpen") as? [String: Double] ?? [:]
        UserDefaults.standard.removeObject(forKey: "loginsOpen")
        for (host, since) in kept where SessionAccess.busyUntil([Date(timeIntervalSince1970: since)]) != nil {
            guard let url = SessionAccess.target("https://" + host)?.url, let t = tab(host, load: url) else { continue }
            Task { await settle(t.web); if await asks(host, t.web) == true || SessionAccess.isCentral(BrowserCredentials.host(t.web.url?.absoluteString ?? "") ?? "") { needsPerson(host) } }
        }
    }

    private var pages: [(id: UUID, host: String?)] {
        AppBrowser.shared.tabs.map { ($0.id, BrowserCredentials.host($0.web.url?.absoluteString ?? "")) }
    }

    private func shownTab(_ host: String) -> BrowserTab? {
        let id = SessionAccess.shownTab(host, own: tabs, pages: pages)
        return AppBrowser.shared.tabs.first { $0.id == id }
    }

    /// One notification per site until it is done; a click on it, and the menu bar, open the tab.
    private func needsPerson(_ host: String) {
        guard let t = shownTab(host) else { return }
        let new = waiting[host] == nil
        waiting[host] = t.web.url?.absoluteString ?? ""
        if new {
            if let central = SessionAccess.central(for: host) { Task { atAsk[host] = SessionAccess.loginKeys(await Self.cookies(), host: central) } }
            NotifyRouter.shared.onLogin = { [weak self] h in _ = self?.show(h) }
            let site = Demo.mask(SessionAccess.siteName(host))
            Notify.loginNeeds(L("\(site) needs you for a moment", "\(site) braucht dich kurz"), stuck[host] == "passkey" ? L(SessionAccess.passkeyTodo.en, SessionAccess.passkeyTodo.de)
                : L("Confirm the account", "Konto bestätigen"), host: host)
        }
        guard watcher == nil else { return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                await self.lookAtWaiting()
                if self.waiting.isEmpty { self.watcher = nil; return }
            }
        }
    }

    /// Done once the tab is gone, or has moved on to a page that is no sign-in page and asks for nothing. Never loads anything.
    private func lookAtWaiting() async {
        for (host, was) in waiting {
            // A page that moves on without a new address would wait for ever: after `signInHold` it ends anyway.
            if let t = shownTab(host), SessionAccess.busyUntil([waitingSince[host] ?? .distantPast]) != nil {
                lastUse[host] = Date()
                guard !t.web.isLoading, t.web.url?.absoluteString != was,
                      let on = BrowserCredentials.host(t.web.url?.absoluteString ?? ""), !SessionAccess.isCentral(on) else { continue }
                guard await asks(on, t.web) == false else { continue }
                unstick(host)
                if let central = SessionAccess.central(for: host) { unstick(central) }
                // Signed in by hand: often only storage or session cookies change, so the old verdict is dropped.
                UserDefaults.standard.set(SessionAccess.forgetting(Self.checkedKept, host), forKey: "loginsChecked")
            }
            waiting[host] = nil
            stuck = SessionAccess.releasing(stuck) { shownTab($0) != nil }
            Notify.remove(Notify.loginId(host))
        }
    }

    /// Whether the page still asks for a password or a code; nil when it could not be read.
    private func asks(_ host: String, _ web: WKWebView) async -> Bool? {
        let r = await run(SessionAccess.look, ["host": host], in: web)
        guard r["result"] as? String == "ok" else { return nil }
        return r["password"] as? Bool == true || r["code"] as? Bool == true
    }

    /// Brings the window or tab that waits for the person to the front. Loads nothing; false when there is none.
    @discardableResult func show(_ host: String) -> Bool {
        if SessionAsks.shared.queue.contains(where: { $0.host == host || $0.host == SessionAccess.central(for: host) }) {
            SessionAsks.shared.bringUp()
            return true
        }
        // The tab that waits: the app's own, else the one of its central sign-in page.
        let key = waiting[host] == nil ? SessionAccess.central(for: host).flatMap { waiting[$0] == nil ? nil : $0 } ?? host : host
        guard let t = shownTab(key) else { return false }
        AppBrowser.shared.open(); AppBrowser.shared.current = t.id
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    // MARK: the tab

    /// The tab sessions use for a host; `load`: go to this address. The tab the person looks at stays in front.
    private func tab(_ host: String, load url: URL?) -> BrowserTab? {
        let browser = AppBrowser.shared
        if let t = browser.tabs.first(where: { $0.id == tabs[host] }) {
            if let url { t.web.load(URLRequest(url: url)) }
            return t
        }
        guard let url else { return nil }
        let front = browser.current
        let t = browser.newTab(url, script: AutoLogins.framesWhileHidden)
        if let front { browser.current = front }
        t.keep = true   // closeIdleTabs is what closes these
        if t.web.frame.isEmpty { t.web.setFrameSize(NSSize(width: 1280, height: 840)) }   // a page without a size shows nothing
        tabs[host] = t.id
        lastUse[host] = Date()
        startSweeper()
        return t
    }

    private func startSweeper() {
        guard sweeper == nil else { return }
        sweeper = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let self else { return }
                self.closeIdleTabs()
                if self.tabs.isEmpty { self.sweeper = nil; return }
            }
        }
    }

    /// Closes the tabs this class made that no session has used for `tabIdle`. Kept: a login waiting for the person (stuck),
    /// a sign-in that runs, and the tab in front. Afterwards `login-page` and `login-request` open the page again; click and type
    /// answer "no-page" until then.
    func closeIdleTabs(now: Date = Date()) {
        let browser = AppBrowser.shared
        for (host, id) in tabs {
            guard browser.tabs.contains(where: { $0.id == id }) else { tabs[host] = nil; lastUse[host] = nil; continue }
            let idle = now.timeIntervalSince(lastUse[host] ?? .distantPast) > Self.tabIdle
            guard idle, stuck[host] == nil, waiting[host] == nil, signingIn[host] == nil, browser.current != id else { continue }
            browser.close(id)
            tabs[host] = nil
            lastUse[host] = nil
        }
    }

    func run(_ script: String, _ args: [String: Any], in web: WKWebView) async -> [String: Any] {
        let r = try? await web.callAsyncJavaScript(script, arguments: args, in: nil, contentWorld: .defaultClient)
        return r as? [String: Any] ?? ["result": "failed"]
    }

    /// Waits until the page has loaded and its text stopped growing (at most 20 s).
    func settle(_ web: WKWebView) async {
        var last = -1
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !web.isLoading else { continue }
            let n = (try? await web.callAsyncJavaScript("return document.body ? document.body.innerText.length : 0", arguments: [:], in: nil, contentWorld: .defaultClient)) as? Int ?? 0
            if n > 0, n == last { return }
            last = n
        }
    }

    // MARK: commands

    static func isAutomatic(_ host: String) -> Bool { BrowserLogins.store.automatic().contains { $0.host == host } }

    /// Whether the automatic sign-in may run for an entry of this account now.
    private func canSignIn(_ host: String, account: String) -> Bool {
        stuck[host] == nil && BrowserLogins.store.automatic().contains { $0.host == host && (!SessionAccess.isCentral(host) || SessionAccess.fits($0, account: account)) }
    }

    private func request(_ url: URL, _ host: String, _ session: String, proposed: Bool, account: String) async -> String {
        if canSignIn(host, account: account) { return await automatic(url, host) }
        // Asked again while the window is still up (`logins wait` that ran out): one window, not a second one.
        if SessionAsks.shared.queue.contains(where: { $0.host == host && ($0.kind == .signIn || $0.isStore) }) { return "needs-person" }
        let logins = SessionAccess.usable(BrowserLogins.store.list(), on: host, account: account)
        guard let first = logins.first else {
            switch await SessionAsks.shared.ask(SessionAsk(kind: .store(proposed: proposed), host: host, session: session, account: account)) {
            case .yes(let new):
                stuck[host] = nil
                if canSignIn(host, account: account) { return await automatic(url, host) }
                guard let new else { return "no-login" }
                return Self.filled(await fill(new, url, host))
            case .no: return proposed ? "discarded" : "denied"
            case .timeout: return "no-login"
            }
        }
        switch await SessionAsks.shared.ask(SessionAsk(kind: .signIn, host: host, session: session, logins: logins, account: account)) {
        case .yes(let chosen):
            return Self.filled(await fill(chosen ?? first, url, host))
        case .no: return "denied"
        case .timeout: return "timed-out"
        }
    }

    private static func filled(_ answer: String) -> String {
        ["both": "filled", "password": "filled", "user": "filled-user", "cancelled": "denied", "none": "no-form"][answer] ?? answer
    }

    // MARK: the automatic sign-in

    /// Signs in at `url` with the login the person made automatic: signed-in | no-form | needs-person | host | failed. When only the
    /// person gets further, the page comes to the front, unless this runs in the background.
    func automatic(_ url: URL, _ host: String, background: Bool = false) async -> String {
        if let running = signingIn[host] { return await running.value }
        let task = Task { () -> String in
            let had = tab(host, load: nil) != nil
            guard let t = tab(host, load: url) else { return "failed" }
            await settle(t.web)
            var r = await signIn(host, t.web, central: SessionAccess.isCentral(host) && BrowserCredentials.host(url.absoluteString) != host)
            if r != "signed-in", let page = t.web.url, let on = BrowserCredentials.host(page.absoluteString) {
                let seen = await run(SessionAccess.look, ["host": on], in: t.web)
                if seen["signIn"] as? Bool != true, SessionAccess.wantsPasskey(url: page.absoluteString, text: seen["text"] as? String ?? "") { r = "passkey" }
            }
            AutoLogins.log(host, "sign-in: \(r)", session: "Deploy Center")
            if r == "signed-in" { await keep(r, host) }
            if AutoLogins.todo(r) == nil {
                if background, !had { AppBrowser.shared.close(t.id) }
                return r == "none" ? "no-form" : r
            }
            stuck[host] = r
            needsPerson(host)
            await keep("needs-person", host)
            if !background { AppBrowser.shared.open(); AppBrowser.shared.current = t.id }
            return "needs-person"
        }
        signingIn[host] = task
        defer { signingIn[host] = nil }
        return await task.value
    }

    /// Fills in and presses the button: the user name first where the page asks for it alone, then the password, each once.
    /// `central`: another site sent us here, so only leaving for a site of this sign-in is success; a page without a form is for the
    /// person (choose an account, confirm on the phone).
    private func signIn(_ host: String, _ web: WKWebView, central: Bool) async -> String {
        guard let login = BrowserLogins.store.automatic().first(where: { $0.host == host }) else { return "failed" }
        var pressed = ""
        while true {
            guard BrowserCredentials.matches(page: web.url, entry: host) else { return pressed == "password" || Self.left(host, web) ? "signed-in" : "host" }
            let look = await run(AutoLogins.submit, ["host": host, "go": false], in: web), asks = look["result"] as? String ?? "failed"
            if asks == "none" {
                if central { return pressed == "password" ? "code" : "no-button" }
                let kept = await lookInStorage(host, web)
                return kept || pressed == "password" ? "signed-in" : "none"
            }
            guard asks == "password" || (asks == "user" && pressed.isEmpty) else { return asks == "user" ? "rejected" : asks }
            if pressed == "password" { return look["code"] as? Bool == true ? "rejected-code" : "rejected" }
            let filled = await BrowserLogins.fillAnswer(login, in: web, automatic: true)
            guard asks == "password" ? ["both", "password"].contains(filled) : filled == "user" else { return "failed" }
            let went = await run(AutoLogins.submit, ["host": host, "go": true], in: web)["result"] as? String ?? "failed"
            guard went == asks else { return went }
            pressed = asks
            // The page answers when it is ready: the form stays until then, up to 15 s.
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                // no-button: the form is still there, its button is busy sending
                if !web.isLoading, ![asks, "no-button"].contains(await run(AutoLogins.submit, ["host": host, "go": false], in: web)["result"] as? String ?? "") { break }
            }
            await settle(web)
        }
    }

    /// Whether the page is now on a site that signs in at `host`: the sign-in there is done.
    private static func left(_ host: String, _ web: WKWebView) -> Bool {
        (web.url?.host?.lowercased()).flatMap(SessionAccess.central) == host
    }

    /// The person signs in there themselves, or changed the login: the automatic sign-in may try again.
    func unstick(_ host: String) { stuck[host] = nil }

    /// Opens the page in front of the person and fills in its form after Touch ID. Only after their click. Answers like fillAnswer.
    func fill(_ login: SavedLogin, _ url: URL, _ host: String) async -> String {
        guard let t = tab(host, load: url) else { return "failed" }
        AppBrowser.shared.open(); AppBrowser.shared.current = t.id
        await settle(t.web)
        guard BrowserCredentials.matches(page: t.web.url, entry: host) else { return Self.left(host, t.web) ? "signed-in" : "host" }
        let form = (try? await t.web.callAsyncJavaScript(SessionAccess.hasForm, arguments: [:], in: nil, contentWorld: .defaultClient)) as? Bool
        guard form == true else { _ = await lookInStorage(host, t.web); return "none" }
        let filled = await BrowserLogins.fillAnswer(login, in: t.web)
        if ["both", "password", "user"].contains(filled) { needsPerson(host) }
        return filled
    }

    private func page(_ url: URL, _ host: String, _ session: String, reload: Bool, account: String) async -> [String: Any] {
        if let no = await granted(.read, host, session) { return Self.result(no) }
        // Without a path the page is read as it is now (after a click), when the tab is still on this host.
        let open = tab(host, load: nil)
        let stay = !reload && BrowserCredentials.matches(page: open?.web.url, entry: host)
        var finished = false
        if let central = SessionAccess.central(for: host), let before = atAsk[host] {
            finished = !SessionAccess.loginKeys(await Self.cookies(), host: central).subtracting(before).isEmpty
        }
        if let central = SessionAccess.central(for: host),
           SessionAccess.signInUnderWay(reload: reload, current: BrowserCredentials.host(open?.web.url?.absoluteString ?? ""), host: host,
                                        automatic: canSignIn(central, account: account), finished: finished) {
            needsPerson(host)
            return Self.result("needs-person")
        }
        guard let t = tab(host, load: stay ? nil : url) else { return Self.result("failed") }
        await settle(t.web)
        // Signed out, and the site signs in on a central page: once by itself there, then the page that was asked for.
        if let central = SessionAccess.central(for: host) {
            if BrowserCredentials.matches(page: t.web.url, entry: central) {
                guard canSignIn(central, account: account) else { return Self.result(stuck[central] == nil ? "signed-out" : "needs-person") }
                let again = await automatic(url, central)
                guard again == "signed-in" else { return Self.result(again) }
                t.web.load(URLRequest(url: url))
                await settle(t.web)
            }
            if BrowserCredentials.matches(page: t.web.url, entry: host) { stuck[central] = nil }
        }
        guard BrowserCredentials.matches(page: t.web.url, entry: host) else { return Self.result("host") }
        var r = await run(SessionAccess.read, ["host": host], in: t.web)
        // The sign-in has run out: once again by itself, then the page that was asked for.
        if r["signIn"] as? Bool == true, Self.isAutomatic(host), stuck[host] == nil {
            let again = await automatic(t.web.url ?? url, host)
            guard again == "signed-in" else { return Self.result(again) }
            t.web.load(URLRequest(url: url))
            await settle(t.web)
            r = await run(SessionAccess.read, ["host": host], in: t.web)
        }
        guard r["result"] as? String == "ok" else { return Self.result(r["result"] as? String ?? "failed") }
        let text = r["text"] as? String ?? ""
        return ["ok": true, "result": "ok", "url": LogTools.maskSecrets(HostBrowser.plain(r["url"] as? String)), "title": LogTools.maskSecrets(r["title"] as? String ?? ""),
                "text": String(LogTools.maskSecrets(text).prefix(SessionAccess.textLimit)), "truncated": text.count > SessionAccess.textLimit,
                "fields": (r["fields"] as? [String] ?? []).map(LogTools.maskSecrets),
                "buttons": (r["buttons"] as? [String] ?? []).map(LogTools.maskSecrets), "signInForm": r["signIn"] as? Bool ?? false]
    }

    /// A click can send the app's tab to Google or Shopify: the person has to go on there, in a tab they do not see.
    private func watchForSignIn(_ host: String, _ web: WKWebView) {
        guard !SessionAccess.isCentral(host) else { return }
        Task {
            await settle(web)
            if SessionAccess.isCentral(BrowserCredentials.host(web.url?.absoluteString ?? "") ?? "") { needsPerson(host) }
        }
    }

    /// signed-in | signed-out | needs-person | unknown. Looks at the site's tabs that are open already; only an old central
    /// sign-in tab is loaded again, so a confirmation the person is in the middle of stays. Without one, the front page is opened.
    private func check(_ url: URL, _ host: String) async -> String {
        let central = SessionAccess.central(for: host), hosts = [host, central].compactMap { $0 }
        var open = AppBrowser.shared.tabs.filter { t in
            SessionAccess.belongs(own: tabs[host] == t.id, on: BrowserCredentials.host(t.web.url?.absoluteString ?? "") ?? "",
                                  url: t.web.url?.absoluteString ?? "", host: host)
        }
        if open.isEmpty {
            var root = URLComponents(url: url, resolvingAgainstBaseURL: false)
            root?.path = "/"; root?.query = nil; root?.fragment = nil
            guard let front = root?.url, let t = tab(host, load: front) else { return "failed" }
            await settle(t.web)
            open = [t]
        }
        let underWay = SessionAccess.busyUntil(hosts.compactMap { waitingSince[$0] }) != nil
        let cookies = await Self.cookies()
        var kept = ["connected", "expiring"].contains(SessionAccess.state(host: host, cookies: cookies, seenBefore: false))
        var seen: [SessionAccess.Seen] = []
        for t in open {
            if !underWay, central != nil, BrowserCredentials.host(t.web.url?.absoluteString ?? "") == central { t.web.reload() }
            if t.web.isLoading { await settle(t.web) }
            hosts.forEach { lastUse[$0] = Date() }
            guard let on = BrowserCredentials.host(t.web.url?.absoluteString ?? ""), hosts.contains(on) else { continue }
            let r = await run(SessionAccess.look, ["host": on], in: t.web)
            guard r["result"] as? String == "ok" else { continue }
            let page = r["url"] as? String ?? ""
            let tab = SessionAccess.Seen(onHost: on == host, onCentral: on == central, form: r["signIn"] as? Bool == true, code: r["code"] as? Bool == true,
                                         passkey: SessionAccess.wantsPasskey(url: page, text: r["text"] as? String ?? ""),
                                         challenge: page.contains("/challenge/"), link: r["link"] as? Bool == true)
            // A password field first: a passkey button beside it asks for nothing, and the automatic sign-in may go on.
            if tab.form, stuck[on] == "passkey" { stuck[on] = nil } else if tab.passkey, !tab.form { stuck[on] = "passkey" }
            if !kept, central == nil, tab.onHost, !tab.form { kept = await lookInStorage(host, t.web) }
            seen.append(tab)
        }
        var verdict = SessionAccess.verdict(seen, kept: kept)
        if verdict == "signed-in" {
            hosts.forEach { stuck[$0] = nil }
        } else if stuck[host] != nil || seen.contains(where: \.onCentral) && central.map({ stuck[$0] != nil }) == true {
            verdict = "needs-person"
        }
        await keep(verdict == "unknown" ? nil : verdict, host)
        if verdict == "needs-person" { needsPerson(host) }
        return verdict
    }

    private func click(_ text: String, row: String, _ host: String, _ session: String) async -> String {
        if let no = await granted(.act, host, session) { return no }
        guard let t = tab(host, load: nil) else { return "no-page" }
        let found = await run(SessionAccess.click, ["host": host, "wanted": text, "row": row, "expected": ""], in: t.web)
        guard let label = found["label"] as? String else { return found["result"] as? String ?? "failed" }
        if SessionAccess.isSensitive(label) {
            switch await SessionAsks.shared.ask(SessionAsk(kind: .click(label), host: host, session: session)) {
            case .yes: break
            case .no: return "denied"
            case .timeout: return "timed-out"
            }
        }
        let said = await run(SessionAccess.click, ["host": host, "wanted": text, "row": row, "expected": label], in: t.web)["result"] as? String ?? "failed"
        if said == "ok" { watchForSignIn(host, t.web) }
        return said
    }

    private func type(_ text: String, into field: String, _ host: String, _ session: String) async -> String {
        if let no = await granted(.act, host, session) { return no }
        guard let t = tab(host, load: nil) else { return "no-page" }
        return await run(SessionAccess.type, ["host": host, "wanted": field, "text": text], in: t.web)["result"] as? String ?? "failed"
    }
}
