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
    static func state(host: String, cookies: [(name: String, domain: String, expires: Date?)], seenBefore: Bool, inStorage: Bool = false, now: Date = Date()) -> String {
        if inStorage { return "connected" }
        let ends = cookies.filter { covers($0.domain, host) && looksLikeLogin($0.name) }.map { $0.expires ?? .distantFuture }
        guard let end = ends.max(), end > now else { return seenBefore ? "expired" : "missing" }
        return end.timeIntervalSince(now) > 3 * 86_400 ? "connected" : "expiring"
    }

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
    // Also inside open shadow roots (web components). `up` crosses their border and slots, so "inside" means what is drawn inside.
    const deep = root => [...root.querySelectorAll('*')].flatMap(e => [e, ...(e.shadowRoot ? deep(e.shadowRoot) : [])]);
    const every$ = deep(document);
    const up = n => n.assignedSlot || n.parentElement || (n.getRootNode && n.getRootNode().host) || null;
    const holds = (a, b) => { for (let n = b; n; n = up(n)) if (n === a) return true; return false; };
    const formOf = e => { if (e.form) return e.form; for (let n = e; n; n = up(n)) if (n.tagName === 'FORM') return n; return null; };
    const inputs = every$.filter(e => e.matches('input,textarea') && !e.disabled && !e.readOnly && vis(e)
      && (e.tagName === 'TEXTAREA' || /^(text|email|tel|search|url|number|date|)$/.test(e.type)));
    const names = e => [e.getAttribute('aria-label'), ...[...(e.labels || [])].map(l => l.innerText), e.placeholder, e.name, e.id].map(norm).filter(Boolean);
    const closed = e => /one-time-code|^cc-|password/i.test(e.autocomplete || '')
      || names(e).some(n => /otp|one.?time|2fa|mfa|totp|passcode|passwor|kennwort|\\bpin\\b|\\bcode\\b|verif|cvc|cvv|iban|card.?number|kartennummer/i.test(n));
    const secret = () => every$.some(e => e.matches('input[type=password]'));
    // Fields that are never filled or named, seen or not: passwords, codes, cards, tokens, keys.
    const isSecret = e => (e.tagName === 'INPUT' || e.tagName === 'TEXTAREA') && e.type !== 'hidden' && (e.type === 'password' || closed(e)
      || names(e).some(n => /token|secret|api.?key|access.?key|private.?key|schlüssel|credential/i.test(n)));
    const secrets = every$.filter(isSecret);

    """

    /// Where a session may act on a page that has such fields: per form, not per page. Sign-in, registration, password and
    /// payment pages stay closed as a whole.
    static let guardActs = """
    const person = /\\b(log[-_ ]?in|sign[-_ ]?(in|up)|regist|oauth|auth\\b|sso\\b|passwor|kennwort|anmeld|checkout|payment|billing|zahlung|kasse\\b)/i;
    const closedPage = () => secrets.length > 0 && (person.test(location.pathname + location.hash)
      || [document.title, ...every$.filter(e => e.matches('h1,h2,legend') && vis(e)).map(h => h.innerText)].some(t => person.test(norm(t)))
      || secrets.some(s => /current-password|one-time-code|^cc-/i.test(s.autocomplete || ''))
      || every$.some(e => e.matches('iframe[src*="stripe.com"],iframe[src*="paypal.com"],iframe[src*="adyen.com"],iframe[src*="braintree"]'))
      // A few fields with a user name and a password are a sign-in form, whatever the page calls itself.
      || secrets.some(s => { if (s.type !== 'password' || !shown(s)) return false;
          const near = (s.form ? [...s.form.elements] : every$).filter(e => e.tagName === 'INPUT').filter(i => shown(i) && !/^(hidden|submit|button|checkbox|radio)$/.test(i.type));
          return near.length <= 3 && near.some(i => /^(email)$/.test(i.type) || /username|email/i.test(i.autocomplete || '') || names(i).some(n => /user|e-?mail|benutzer/i.test(n))); }));
    if (closedPage()) return {result: 'password-page'};
    const area = 'section,fieldset,article,form,dialog,[role=region],[role=dialog]';
    // True when nothing secret belongs to what `e` sends or changes.
    const apart = e => { const form = formOf(e); return secrets.every(s => {
      if (s === e) return false;
      const other = formOf(s);
      if (form) return other !== form && !holds(form, s) && !(other && holds(other, e));
      if (other && holds(other, e)) return false;
      // A field or a real link outside a form sends nothing of another form by itself.
      if (other && (e.tagName === 'INPUT' && !/^(button|submit)$/.test(e.type) || e.tagName === 'TEXTAREA'
          || e.tagName === 'A' && /^(https?:|\\/)/.test(e.getAttribute('href') || ''))) return true;
      let top = e; while (top && !holds(top, s)) top = up(top);
      const branch = x => { while (up(x) && up(x) !== top) x = up(x); return x; };
      return !!top && top !== e && branch(e).matches(area) && branch(s).matches(area);
    }); };
    // Nothing found: say when parts of the page are out of reach (frames, components that keep their content closed).
    const missing = () => ({result: every$.some(e => vis(e) && (e.tagName === 'IFRAME'
      || e.tagName.includes('-') && !e.shadowRoot && !e.children.length && !norm(e.textContent))) ? 'out-of-reach' : 'not-found'});

    """

    /// The visible text of the page, the names of its fields (never their values) and of its buttons without a text (icons, switches),
    /// also those in web components: `innerText` has neither.
    static let read = common + """
    const inside = every$.filter(e => e.matches('button,[role=button]') && vis(e) && e.getRootNode() !== document)
      .map(e => norm(e.innerText || [...e.querySelectorAll('slot')].map(s => s.assignedNodes({flatten: true}).map(n => n.textContent).join(' ')).join(' ')))
      .filter(n => n && n.length <= 80);
    const icons = every$.filter(e => e.matches('button,summary,[role=button],[role=switch]') && vis(e) && !norm(e.innerText))
      .map(e => norm(e.getAttribute('aria-label') || e.title)).filter(n => n && n.length <= 80);
    return {result: 'ok', url: location.href, title: document.title, text: (document.body && document.body.innerText) || '',
      fields: inputs.filter(e => !isSecret(e)).map(e => names(e)[0] || '').filter(Boolean).slice(0, 100),
      buttons: [...new Set(icons)].slice(0, 100), componentButtons: [...new Set(inside)].slice(0, 100), signIn: secret()};
    """

    /// Finds the one element with that text (with `row`: the one whose own row also has that text as a line); clicks it only when `expected` is what was found (and approved) before.
    static let click = common + guardActs + """
    // A component's button shows the text its host was given (a slot), which `innerText` of the button does not have.
    const slotted = e => [...e.querySelectorAll('slot')].map(s => s.assignedNodes({flatten: true}).map(n => n.textContent).join(' ')).join(' ');
    const words = e => [e.innerText, slotted(e), e.tagName === 'INPUT' ? e.value : '', e.getAttribute('aria-label'), e.title].map(norm).filter(Boolean);
    const all = every$.filter(e => e.matches('a,button,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[role=switch],'
      + '[role=option],input[type=submit],input[type=button],input[type=checkbox],input[type=radio]') && !e.disabled && vis(e))
      .map(e => ({e, w: [...words(e), ...(e.tagName === 'INPUT' ? names(e) : [])]})).filter(x => x.w.some(w => same(w, wanted)));
    const every = all.filter(x => !all.some(y => y !== x && holds(x.e, y.e)));
    // A row is the largest part of the page around an element that holds no other element of that name.
    const around = x => { let r = x.e; while (up(r) && !every.some(y => y !== x && holds(up(r), y.e))) r = up(r); return r; };
    const hits = row === '' ? every : every.filter(x => (around(x).innerText || '').split('\\n').some(l => same(l, row)));
    if (hits.length !== 1) return hits.length ? {result: 'several'} : missing();
    if (!apart(hits[0].e)) return {result: 'secret-form'};
    const e = hits[0].e, label = [...new Set(hits[0].w)].join(' · ') + (e.href ? ' → ' + e.href.split(/[?#]/)[0] : '') + (row === '' ? '' : ' (' + norm(row) + ')');
    if (expected === '') return {result: 'found', label};
    if (label !== expected) return {result: 'changed'};
    e.click();
    return {result: 'ok'};
    """

    /// Types into the one field with that name; password, code and card fields are refused. Never submits.
    static let type = common + guardActs + """
    const hits = inputs.filter(e => names(e).some(n => same(n, wanted)));
    if (hits.length !== 1) return hits.length ? {result: 'several'} : missing();
    const e = hits[0];
    if (isSecret(e)) return {result: 'closed-field'};
    if (!apart(e)) return {result: 'secret-form'};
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
        case "needs-person": return "the page needs the person (second factor, CAPTCHA or a refused password); it is open in Deploy Center"
        case "signed-out": return "signed out: this site signs in on a central page (Google, Shopify) and no automatic sign-in fits; ask for it: deploys logins request <id>"
        case "no-login": return "no login stored for this host; the person can add one in Deploy Center (Logins)"
        case "timed-out": return "nobody answered in time"
        case "no-form": return "no login form on that page (already signed in, or the form is at another path)"
        case "host": return "the page is on another host now; nothing was read or done there"
        case "no-page": return "open the page first: deploys logins page <id>"
        case "password-page": return "a sign-in, password or payment page: only the person acts here"
        case "out-of-reach": return "not found; parts of this page are in frames or closed components a session cannot reach"
        case "secret-form": return "that belongs to a form or area with a password, code or token field (or it is not clear that it does not): only the person acts there"
        case "closed-field": return "password, code, card and token fields stay with the person"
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
    @Published private(set) var queue: [SessionAsk] = []
    private var waiting: [UUID: CheckedContinuation<SessionAsk.Answer, Never>] = [:]
    private var window: NSWindow?

    func ask(_ a: SessionAsk) async -> SessionAsk.Answer {
        if SessionLogins.shared.allowsAll, let yes = a.answerForAll { return yes }
        return await withCheckedContinuation { c in
            waiting[a.id] = c
            queue.append(a)
            if queue.count == 1 { startClock(a) }
            if window == nil {
                NotifyRouter.shared.onAsk = { [weak self] in self?.front() }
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
                Notify.sessionAsk(L("A Claude session waits for you", "Eine Claude-Session wartet auf dich"), a.host + (a.account.isEmpty ? "" : " · " + Demo.mask(a.account)))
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
        case .act: return L("For 8 hours or until Deploy Center quits. Never in password, code or token fields. Delete, pay, send and publish are asked each time, recognised by the button's words.",
                            "8 Stunden lang oder bis Deploy Center beendet wird. Nie in Passwort-, Code- oder Tokenfelder. Löschen, Bezahlen, Senden und Veröffentlichen wird jedes Mal gefragt, erkannt am Text des Knopfs.")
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
                    Button(L("Store login", "Zugang hinterlegen")) { Task { await store() } }.disabled(password.isEmpty)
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
            // Proposed only to someone who uses the automatic sign-in, and never for a bank or a mailbox.
            automatic = isStore && !AutoLogins.isDelicate(ask.host) && !BrowserLogins.store.automatic().isEmpty
        }
    }

    private func store() async {
        let new = SavedLogin(host: ask.host, user: user.isEmpty ? SavedLogin.passwordOnly : user), logins = BrowserLogins.store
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
        password = ""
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
    private var signingIn: [String: Task<String, Never>] = [:]
    /// Hosts found signed in without a cookie, and when. Counts for a day, then the page is looked at again.
    private var storageSeen: [String: Date] = [:]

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
        let session = SessionAccess.name(req["session"] as? String), answer: [String: Any]
        let account = SessionAccess.name(req["account"] as? String, empty: "")
        switch cmd {
        case "login-request": answer = Self.result(await request(url, SessionAccess.central(for: host) ?? host, session, proposed: req["proposed"] as? Bool ?? false,
                                                                  account: account))
        case "login-page": answer = await page(url, host, session, reload: req["reload"] as? Bool ?? false, account: account)
        case "login-click": answer = Self.result(await click(req["text"] as? String ?? "", row: req["field"] as? String ?? "", host, session))
        case "login-type": answer = Self.result(await type(req["text"] as? String ?? "", into: req["field"] as? String ?? "", host, session))
        default: return ["ok": false, "error": "unknown command"]
        }
        lastUse[host] = Date()
        AutoLogins.log(host, "\(cmd.dropFirst(6)): \(answer["result"] as? String ?? "failed")", session: session)
        return answer
    }

    private static func result(_ r: String) -> [String: Any] {
        ["ok", "filled", "filled-user", "signed-in"].contains(r) ? ["ok": true, "result": r] : ["ok": false, "result": r, "error": SessionAccess.explain(r)]
    }

    /// Yes or no per entry, and the sign-in state of this browser. Never a user name or a value.
    private func stored(_ entries: [[String: Any]]) async -> [String: Any] {
        let hosts = Set(BrowserLogins.store.list().map(\.host)), cookies = await Self.cookies(), seen = LoginsOverview.seen
        var have: [String: Bool] = [:], state: [String: String] = [:]
        for e in entries {
            guard let id = e["id"] as? String, let (_, h) = SessionAccess.target(e["url"] as? String) else { continue }
            have[id] = hosts.contains(h) || SessionAccess.central(for: h).map(hosts.contains) == true
            state[id] = SessionAccess.state(host: h, cookies: cookies, seenBefore: seen.contains(h), inStorage: inStorage(h))
        }
        return ["ok": true, "stored": have, "browser": state]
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
            guard idle, stuck[host] == nil, signingIn[host] == nil, browser.current != id else { continue }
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
        let logins = BrowserLogins.store.list().filter { $0.host == host }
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
            let r = await signIn(host, t.web, central: SessionAccess.isCentral(host) && BrowserCredentials.host(url.absoluteString) != host)
            AutoLogins.log(host, "sign-in: \(r)", session: "Deploy Center")
            if AutoLogins.todo(r) == nil {
                if background, !had { AppBrowser.shared.close(t.id) }
                return r == "none" ? "no-form" : r
            }
            stuck[host] = r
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
        return await BrowserLogins.fillAnswer(login, in: t.web)
    }

    private func page(_ url: URL, _ host: String, _ session: String, reload: Bool, account: String) async -> [String: Any] {
        if let no = await granted(.read, host, session) { return Self.result(no) }
        // Without a path the page is read as it is now (after a click), when the tab is still on this host.
        let open = tab(host, load: nil)
        let stay = !reload && BrowserCredentials.matches(page: open?.web.url, entry: host)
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
                "buttons": (r["buttons"] as? [String] ?? []).map(LogTools.maskSecrets),
                "componentButtons": (r["componentButtons"] as? [String] ?? []).map(LogTools.maskSecrets), "signInForm": r["signIn"] as? Bool ?? false]
    }

    private func click(_ text: String, row: String, _ host: String, _ session: String) async -> String {
        if SessionAccess.isCentral(host) { return "password-page" }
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
        return await run(SessionAccess.click, ["host": host, "wanted": text, "row": row, "expected": label], in: t.web)["result"] as? String ?? "failed"
    }

    private func type(_ text: String, into field: String, _ host: String, _ session: String) async -> String {
        if SessionAccess.isCentral(host) { return "password-page" }
        if let no = await granted(.act, host, session) { return no }
        guard let t = tab(host, load: nil) else { return "no-page" }
        return await run(SessionAccess.type, ["host": host, "wanted": field, "text": text], in: t.web)["result"] as? String ?? "failed"
    }
}
