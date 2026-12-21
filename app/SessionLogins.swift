// Deploy Center — lets a Claude session work in the built-in browser with the person's sign-ins (`deploys logins request|page|
// click|type`, lib/x-logins.sh). The requests arrive through ClaudeBridge (ClaudeBrowser.swift). The person decides:
//   request  every time: a window names host and session, then Touch ID, then the form is filled in. Never submitted.
//   page     reading: once per host, for 8 hours or until the app quits.
//   click, type   a second approval per host, same time; a click that looks like delete, pay, send or publish is asked each time.
// A session only ever learns whether it worked and the visible text. No password, cookie or one-time code leaves the app. The
// session's name is what it says about itself, so the windows show it as such. Hosts where a click could deploy or act as the
// person (GitHub, Vercel, Render, Claude, ChatGPT and other hosters) are closed to sessions.

import SwiftUI
import AppKit
import WebKit

// MARK: - pure helpers (tested)

enum SessionAccess {
    static let grantSeconds: TimeInterval = 8 * 3600
    static let askSeconds: TimeInterval = 300
    static let textLimit = 60_000

    /// Sites a session never gets to, with everything below them.
    static let closed = ["github.com", "vercel.com", "render.com", "claude.ai", "claude.com", "anthropic.com", "chatgpt.com", "openai.com",
                         "gitlab.com", "bitbucket.org", "netlify.com", "cloudflare.com", "railway.com", "fly.io", "heroku.com", "aws.amazon.com"]

    /// The page and its exact host when a session may ask for it at all: https, standard port, no user in the address, not closed.
    static func target(_ text: String?) -> (url: URL, host: String)? {
        guard let text, let u = URL(string: text), u.scheme?.lowercased() == "https", u.user == nil, u.password == nil, u.port == nil || u.port == 443,
              let h = BrowserCredentials.host(text), !closed.contains(where: { WebPolicy.under(h, $0) }) else { return nil }
        return (u, h)
    }

    /// What a session calls itself, safe to show: one short line without control or direction characters.
    static func name(_ text: String?) -> String {
        let bad = CharacterSet.controlCharacters.union(.illegalCharacters).union(.newlines)
        let t = String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter { !bad.contains($0) && $0.properties.generalCategory != .format }))
            .trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? L("no name given", "kein Name angegeben") : String(t.prefix(60))
    }

    private static let sensitive = try! NSRegularExpression(pattern:
        #"\b(delet|remov|destroy|eras|discard|pay|buy|purchas|order|check ?out|subscri|refund|transfer|send|submit|publish|post\b|deploy|releas|go live|reset|revoke|invit|confirm)"#
        + #"|lösch|entfern|verwerf|zurücksetz|zahl|kauf|bestell|abonn|erstatt|überweis|send|schick|veröffentlich|posten|live stell|einlad|kündig|widerruf|bestätig"#,
        options: [.caseInsensitive])

    /// Does a button read like delete, pay, send or publish? By its words only, so not gapless.
    static func isSensitive(_ label: String) -> Bool {
        let t = label.precomposedStringWithCanonicalMapping
        return sensitive.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// The sign-in state of a host, from cookie names and expiry dates alone: a hint, not proof (the site may have ended the session).
    /// connected | expiring (within 3 days) | expired (was connected before) | missing
    static func state(host: String, cookies: [(name: String, domain: String, expires: Date?)], seenBefore: Bool, now: Date = Date()) -> String {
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

    private static let common = """
    if (location.protocol !== 'https:' || location.port !== '' || location.hostname.toLowerCase() !== host) return {result: 'host'};
    const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; };
    const norm = s => String(s || '').replace(/\\s+/g, ' ').trim();
    const same = (a, b) => norm(a).toLowerCase() === norm(b).toLowerCase();
    const inputs = [...document.querySelectorAll('input,textarea')].filter(e => !e.disabled && !e.readOnly && vis(e)
      && (e.tagName === 'TEXTAREA' || /^(text|email|tel|search|url|number|date|)$/.test(e.type)));
    const names = e => [e.getAttribute('aria-label'), ...[...(e.labels || [])].map(l => l.innerText), e.placeholder, e.name, e.id].map(norm).filter(Boolean);
    const closed = e => /one-time-code|^cc-|password/i.test(e.autocomplete || '')
      || names(e).some(n => /otp|one.?time|2fa|mfa|totp|passcode|passwor|kennwort|\\bpin\\b|\\bcode\\b|verif|cvc|cvv|iban|card.?number|kartennummer/i.test(n));
    const secret = () => document.querySelector('input[type=password]') !== null;

    """

    /// The visible text of the page and the names of its fields (never their values).
    static let read = common + """
    return {result: 'ok', url: location.href, title: document.title, text: (document.body && document.body.innerText) || '',
      fields: inputs.filter(e => !closed(e)).map(e => names(e)[0] || '').filter(Boolean).slice(0, 100), signIn: secret()};
    """

    /// Finds the one element with that text; clicks it only when `expected` is what was found (and approved) before.
    static let click = common + """
    if (secret()) return {result: 'password-page'};
    const words = e => [e.innerText, e.tagName === 'INPUT' ? e.value : '', e.getAttribute('aria-label'), e.title].map(norm).filter(Boolean);
    const all = [...document.querySelectorAll('a,button,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[role=switch],'
      + '[role=option],input[type=submit],input[type=button],input[type=checkbox],input[type=radio]')].filter(e => !e.disabled && vis(e))
      .map(e => ({e, w: [...words(e), ...(e.tagName === 'INPUT' ? names(e) : [])]})).filter(x => x.w.some(w => same(w, wanted)));
    const hits = all.filter(x => !all.some(y => y !== x && x.e.contains(y.e)));
    if (hits.length !== 1) return {result: hits.length ? 'several' : 'not-found'};
    const e = hits[0].e, label = [...new Set(hits[0].w)].join(' · ') + (e.href ? ' → ' + e.href.split(/[?#]/)[0] : '');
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

// MARK: - asking the person

struct SessionAsk: Identifiable {
    enum Kind: Equatable { case signIn, read, act, click(String) }
    enum Answer { case yes(SavedLogin?), no, timeout }
    let id = UUID()
    let kind: Kind
    let host: String
    let session: String
    var logins: [SavedLogin] = []
}

/// One question at a time in a small window. No default key: a Return typed elsewhere must not approve anything.
@MainActor final class SessionAsks: ObservableObject {
    static let shared = SessionAsks()
    @Published private(set) var queue: [SessionAsk] = []
    private var waiting: [UUID: CheckedContinuation<SessionAsk.Answer, Never>] = [:]
    private var window: NSWindow?

    func ask(_ a: SessionAsk) async -> SessionAsk.Answer {
        Task { try? await Task.sleep(nanoseconds: UInt64(SessionAccess.askSeconds) * 1_000_000_000); self.answer(a.id, .timeout) }
        return await withCheckedContinuation { c in
            waiting[a.id] = c
            queue.append(a)
            if window == nil {
                let w = NSWindow(contentViewController: NSHostingController(rootView: SessionAskView()))
                w.styleMask = [.titled]; w.title = "Deploy Center"; w.level = .floating; w.isReleasedWhenClosed = false
                w.center()
                window = w
            }
            window?.orderFrontRegardless()
            NSApp.requestUserAttention(.criticalRequest)
        }
    }

    func answer(_ id: UUID, _ a: SessionAsk.Answer) {
        guard let c = waiting.removeValue(forKey: id) else { return }
        queue.removeAll { $0.id == id }
        if queue.isEmpty { window?.close(); window = nil }
        c.resume(returning: a)
    }
}

struct SessionAskView: View {
    @ObservedObject var asks = SessionAsks.shared
    var body: some View { if let a = asks.queue.first { SessionAskForm(ask: a).id(a.id) } }
}

struct SessionAskForm: View {
    let ask: SessionAsk
    @State private var login: SavedLogin?

    private var title: String {
        switch ask.kind {
        case .signIn: return L("A session asks to sign in", "Eine Session möchte sich anmelden")
        case .read: return L("A session wants to read pages", "Eine Session möchte Seiten lesen")
        case .act: return L("A session wants to click and type", "Eine Session möchte klicken und tippen")
        case .click: return L("A session wants to click this", "Eine Session möchte das anklicken")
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
        case .click(let label): return "„" + String(label.prefix(300)) + "“"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(verbatim: ask.host).font(.title3.monospaced()).textSelection(.enabled)
            Text(L("Session (its own words, not checked): ", "Session (eigene Angabe, nicht geprüft): ") + ask.session).font(.callout)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ask.logins.count > 1 {
                Picker(L("Login", "Zugang"), selection: $login) { ForEach(ask.logins) { Text(Demo.mask($0.user)).tag(Optional($0)) } }
            }
            HStack {
                Spacer()
                Button(L("Deny", "Ablehnen")) { SessionAsks.shared.answer(ask.id, .no) }.keyboardShortcut(.cancelAction)
                Button(ask.kind == .signIn ? L("Fill in", "Ausfüllen") : L("Allow", "Erlauben")) { SessionAsks.shared.answer(ask.id, .yes(login)) }
            }
        }
        .padding(16).frame(width: 440)
        .onAppear { login = ask.logins.first }
    }
}

// MARK: - the requests

@MainActor final class SessionLogins: ObservableObject {
    static let shared = SessionLogins()
    /// "read|host" or "act|host" → until when. Only in memory: gone when the app quits.
    @Published private(set) var grants: [String: Date] = [:]
    private var tabs: [String: UUID] = [:]

    func revoke() { grants = [:] }

    /// The answer to a `login-…` request; nil for anything else.
    func handle(_ req: [String: Any]) async -> [String: Any]? {
        guard let cmd = req["cmd"] as? String, cmd.hasPrefix("login-") else { return nil }
        if cmd == "login-stored" { return await stored(req["entries"] as? [[String: Any]] ?? []) }
        guard let (url, host) = SessionAccess.target(req["url"] as? String) else { return Self.result("refused") }
        let session = SessionAccess.name(req["session"] as? String)
        switch cmd {
        case "login-request": return Self.result(await request(url, host, session))
        case "login-page": return await page(url, host, session, reload: req["reload"] as? Bool ?? false)
        case "login-click": return Self.result(await click(req["text"] as? String ?? "", host, session))
        case "login-type": return Self.result(await type(req["text"] as? String ?? "", into: req["field"] as? String ?? "", host, session))
        default: return ["ok": false, "error": "unknown command"]
        }
    }

    private static func result(_ r: String) -> [String: Any] {
        ["ok", "filled", "filled-user"].contains(r) ? ["ok": true, "result": r] : ["ok": false, "result": r, "error": SessionAccess.explain(r)]
    }

    /// Yes or no per entry, and the sign-in state of this browser. Never a user name or a value.
    private func stored(_ entries: [[String: Any]]) async -> [String: Any] {
        let hosts = Set(BrowserLogins.store.list().map(\.host)), cookies = await Self.cookies(), seen = LoginsOverview.seen
        var have: [String: Bool] = [:], state: [String: String] = [:]
        for e in entries {
            guard let id = e["id"] as? String, let (_, h) = SessionAccess.target(e["url"] as? String) else { continue }
            have[id] = hosts.contains(h)
            state[id] = SessionAccess.state(host: h, cookies: cookies, seenBefore: seen.contains(h))
        }
        return ["ok": true, "stored": have, "browser": state]
    }

    /// Names, domains and expiry dates of the browser's own store; the values stay where they are.
    static func cookies() async -> [(name: String, domain: String, expires: Date?)] {
        await WKWebsiteDataStore(forIdentifier: AppBrowser.storeID).httpCookieStore.allCookies().map { ($0.name, $0.domain, $0.expiresDate) }
    }

    private func granted(_ kind: SessionAsk.Kind, _ host: String, _ session: String) async -> String? {
        let key = (kind == .read ? "read|" : "act|") + host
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
        let t = browser.newTab(url)
        if let front { browser.current = front }
        if t.web.frame.isEmpty { t.web.setFrameSize(NSSize(width: 1280, height: 840)) }   // a page without a size shows nothing
        tabs[host] = t.id
        return t
    }

    private func run(_ script: String, _ args: [String: Any], in web: WKWebView) async -> [String: Any] {
        let r = try? await web.callAsyncJavaScript(script, arguments: args, in: nil, contentWorld: .defaultClient)
        return r as? [String: Any] ?? ["result": "failed"]
    }

    /// Waits until the page has loaded and its text stopped growing (at most 20 s).
    private func settle(_ web: WKWebView) async {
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

    private func request(_ url: URL, _ host: String, _ session: String) async -> String {
        let logins = BrowserLogins.store.list().filter { $0.host == host }
        guard let first = logins.first else { return "no-login" }
        switch await SessionAsks.shared.ask(SessionAsk(kind: .signIn, host: host, session: session, logins: logins)) {
        case .yes(let chosen):
            let answer = await fill(chosen ?? first, url, host)
            return ["both": "filled", "password": "filled", "user": "filled-user", "cancelled": "denied", "none": "no-form"][answer] ?? answer
        case .no: return "denied"
        case .timeout: return "timed-out"
        }
    }

    /// Opens the page in front of the person and fills in its form after Touch ID. Only after their click. Answers like fillAnswer.
    func fill(_ login: SavedLogin, _ url: URL, _ host: String) async -> String {
        guard let t = tab(host, load: url) else { return "failed" }
        AppBrowser.shared.open(); AppBrowser.shared.current = t.id
        await settle(t.web)
        guard BrowserCredentials.matches(page: t.web.url, entry: host) else { return "host" }
        let form = (try? await t.web.callAsyncJavaScript(SessionAccess.hasForm, arguments: [:], in: nil, contentWorld: .defaultClient)) as? Bool
        guard form == true else { return "none" }
        return await BrowserLogins.fillAnswer(login, in: t.web)
    }

    private func page(_ url: URL, _ host: String, _ session: String, reload: Bool) async -> [String: Any] {
        if let no = await granted(.read, host, session) { return Self.result(no) }
        // Without a path the page is read as it is now (after a click), when the tab is still on this host.
        let open = tab(host, load: nil)
        let stay = !reload && BrowserCredentials.matches(page: open?.web.url, entry: host)
        guard let t = tab(host, load: stay ? nil : url) else { return Self.result("failed") }
        await settle(t.web)
        guard BrowserCredentials.matches(page: t.web.url, entry: host) else { return Self.result("host") }
        let r = await run(SessionAccess.read, ["host": host], in: t.web)
        guard r["result"] as? String == "ok" else { return Self.result(r["result"] as? String ?? "failed") }
        let text = r["text"] as? String ?? ""
        return ["ok": true, "result": "ok", "url": LogTools.maskSecrets(HostBrowser.plain(r["url"] as? String)), "title": LogTools.maskSecrets(r["title"] as? String ?? ""),
                "text": String(LogTools.maskSecrets(text).prefix(SessionAccess.textLimit)), "truncated": text.count > SessionAccess.textLimit,
                "fields": (r["fields"] as? [String] ?? []).map(LogTools.maskSecrets), "signInForm": r["signIn"] as? Bool ?? false]
    }

    private func click(_ text: String, _ host: String, _ session: String) async -> String {
        if let no = await granted(.act, host, session) { return no }
        guard let t = tab(host, load: nil) else { return "no-page" }
        let found = await run(SessionAccess.click, ["host": host, "wanted": text, "expected": ""], in: t.web)
        guard let label = found["label"] as? String else { return found["result"] as? String ?? "failed" }
        if SessionAccess.isSensitive(label) {
            switch await SessionAsks.shared.ask(SessionAsk(kind: .click(label), host: host, session: session)) {
            case .yes: break
            case .no: return "denied"
            case .timeout: return "timed-out"
            }
        }
        return await run(SessionAccess.click, ["host": host, "wanted": text, "expected": label], in: t.web)["result"] as? String ?? "failed"
    }

    private func type(_ text: String, into field: String, _ host: String, _ session: String) async -> String {
        if let no = await granted(.act, host, session) { return no }
        guard let t = tab(host, load: nil) else { return "no-page" }
        return await run(SessionAccess.type, ["host": host, "wanted": field, "text": text], in: t.web)["result"] as? String ?? "failed"
    }
}
