// Deploy Center — takes a key from one signed-in page to a password field of another one (`deploys logins handover`,
// lib/x-logins.sh), so nobody copies it by hand and no session ever sees it. The person approves every single handover: a window
// names both pages, the button that shows the key, the field and the save button; then Touch ID. The key lives in memory only:
// not in the clipboard, a file, the log or the answer. Both pages get a tab of their own that no session can read, closed after.
// The target has to be a password field: anything else could show the key again as text, and sessions may read text.

import AppKit
import LocalAuthentication
import WebKit

enum SecretHandover {
    struct Plan: Equatable {
        let from: URL, fromHost: String, show: String
        let to: URL, toHost: String, field: String, save: String
        /// Both addresses as the person should check them.
        var route: String {
            func place(_ host: String, _ u: URL) -> String { host + SecretHandover.path(u) + (u.query(percentEncoded: true).map { "?" + $0 } ?? "") }
            return place(fromHost, from) + "\n→ " + place(toHost, to)
        }
    }

    /// nil when an address is closed to sessions or not https, a name is missing, or a button reads like delete, reset or send.
    static func plan(_ req: [String: Any]) -> Plan? {
        func words(_ key: String) -> String? {
            guard let t = req[key] as? String, !t.isEmpty, SessionAccess.name(t) == t else { return nil }   // short, no hidden characters
            return t
        }
        guard let (from, fromHost) = SessionAccess.target(req["url"] as? String), let (to, toHost) = SessionAccess.target(req["to"] as? String),
              from.scheme?.lowercased() == "https", to.scheme?.lowercased() == "https",
              let show = words("show"), let field = words("field"), let save = words("save"),
              !SessionAccess.isSensitive(show), !SessionAccess.isSensitive(save) else { return nil }
        return Plan(from: from, fromHost: fromHost, show: show, to: to, toHost: toHost, field: field, save: save)
    }

    static func path(_ url: URL) -> String {
        var p = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        while p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// WebKit draws no frames for a tab nobody sees, and pages that show their content in one (React's streaming) stay empty.
    static let frames = WKUserScript(source: "window.requestAnimationFrame = f => setTimeout(() => f(performance.now()), 16); window.cancelAnimationFrame = clearTimeout;",
                                     injectionTime: .atDocumentStart, forMainFrameOnly: true)

    // MARK: scripts (own content world, like SessionAccess)

    private static let common = SessionAccess.common + """
    if (location.pathname.replace(/\\/+$/, '') !== path) return {result: 'moved'};
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    // Web components keep their buttons in a shadow root.
    const deep = root => [...root.querySelectorAll('*')].flatMap(e => [e, ...(e.shadowRoot ? deep(e.shadowRoot) : [])]);
    const inside = (e, outer) => { for (let n = e; n; n = n.parentNode || n.host) if (n === outer) return true; return false; };
    const buttons = (root, wanted) => {
      const hits = deep(root).filter(e => (e.matches('button,summary,[role=button],[role=switch],input[type=submit],input[type=button]') || /-button$/i.test(e.tagName)) && vis(e)
        && [e.innerText, e.tagName === 'INPUT' ? e.value : '', e.getAttribute('aria-label'), e.title].some(w => same(w, wanted)));
      return hits.filter(e => !hits.some(o => o !== e && inside(o, e)));
    };
    // A page that builds itself up shows its elements a moment after it has loaded.
    const wait = async find => { let r = find(); for (let i = 0; i < 20 && r.length === 0; i++) { await sleep(500); r = find(); } return r; };

    """

    /// Presses the button that shows the key and answers with the one key-like word that was not on the page before.
    static let read = common + """
    const words = () => new Set(deep(document.body).filter(vis).flatMap(e =>
      e.matches('input,textarea') ? (e.type === 'password' ? [] : [e.value]) : e.matches('script,style') ? [] : [...e.childNodes].filter(n => n.nodeType === 3).map(n => n.data))
      .flatMap(t => String(t || '').split(/\\s+/)).filter(t => /^[A-Za-z0-9_+\\/=.-]{16,512}$/.test(t) && /[0-9]/.test(t) && /[A-Za-z]/.test(t)));
    const hits = await wait(() => buttons(document, show));
    if (hits.length !== 1) return {result: hits.length ? 'several' : 'not-found'};
    const before = words();
    hits[0].click();
    let last = '';
    for (let i = 0; i < 20; i++) {
      await sleep(500);
      const fresh = [...words()].filter(t => !before.has(t));
      if (fresh.length > 1) return {result: 'several-keys'};
      if (fresh.length === 1 && fresh[0] === last) return {result: 'ok', key: last};
      last = fresh[0] || '';
    }
    return {result: 'no-key'};
    """

    /// Without a key: is there exactly one such password field and save button? With it: fills in and presses.
    static let write = common + """
    const label = e => [e.getAttribute('aria-label'), ...[...(e.labels || [])].map(l => l.innerText), e.placeholder, e.name, e.id];
    const fields = await wait(() => deep(document).filter(e => e.tagName === 'INPUT' && !e.disabled && !e.readOnly && vis(e) && label(e).some(n => same(n, field))));
    if (fields.length !== 1) return {result: fields.length ? 'several' : 'not-found'};
    const e = fields[0];
    if (e.type !== 'password' || /one-time-code|^cc-|current-password/i.test(e.autocomplete || '')) return {result: 'open-field'};
    const saves = buttons(e.form || document, save);
    if (saves.length !== 1) return {result: saves.length ? 'several' : 'not-found'};
    if (key === '') return {result: 'ok'};
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(e, key);
    e.dispatchEvent(new Event('input', {bubbles: true})); e.dispatchEvent(new Event('change', {bubbles: true}));
    for (let i = 0; i < 10 && saves[0].disabled; i++) await sleep(300);
    if (saves[0].disabled) return {result: 'save-disabled'};
    saves[0].click();
    return {result: 'ok'};
    """

    static func explain(_ result: String) -> String {
        switch result {
        case "moved": return "the page went to another address (signed out?); sign in first: deploys logins request <id>"
        case "several-keys": return "more than one key-like text appeared; nothing was handed over"
        case "no-key": return "no key appeared after that button was pressed; nothing was handed over"
        case "open-field": return "the target is not a plain password field; nothing was handed over"
        case "save-disabled": return "the key was filled in, but the save button stayed disabled; nothing was saved"
        case "refused": return "only https pages of your own apps, and no button that reads like delete, reset or send"
        default: return SessionAccess.explain(result)
        }
    }

    /// The target is checked first, so the key is not shown for nothing. The side that failed, and why; "ok" when save was pressed.
    @MainActor static func move(_ p: Plan, from: WKWebView, to: WKWebView, run: (String, [String: Any], WKWebView) async -> [String: Any]) async -> (side: String, result: String) {
        func enter(_ key: String) async -> String {
            await run(write, ["host": p.toHost, "path": path(p.to), "field": p.field, "save": p.save, "key": key], to)["result"] as? String ?? "failed"
        }
        let ready = await enter("")
        guard ready == "ok" else { return ("target", ready) }
        let got = await run(read, ["host": p.fromHost, "path": path(p.from), "show": p.show], from)
        guard got["result"] as? String == "ok", let key = got["key"] as? String, !key.isEmpty else { return ("source", got["result"] as? String ?? "failed") }
        return ("target", await enter(key))
    }
}

extension SessionLogins {
    func handover(_ req: [String: Any]) async -> [String: Any] {
        func no(_ r: String, _ side: String = "") -> [String: Any] {
            ["ok": false, "result": r, "side": side, "error": (side.isEmpty ? "" : side + " page: ") + SecretHandover.explain(r)]
        }
        guard let p = SecretHandover.plan(req) else { return no("refused") }
        let session = SessionAccess.name(req["session"] as? String)
        func log(_ r: String) { AutoLogins.log(p.toHost, "handover from \(p.fromHost): \(r)", session: session) }
        switch await SessionAsks.shared.ask(SessionAsk(kind: .handover(p), host: p.toHost, session: session)) {
        case .yes: break
        case .no: log("denied"); return no("denied")
        case .timeout: log("timed-out"); return no("timed-out")
        }
        let reason = L("hand over a key from \(p.fromHost) to \(p.toHost)", "einen Schlüssel von \(p.fromHost) an \(p.toHost) übergeben")
        guard (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else { log("denied"); return no("denied") }
        let browser = AppBrowser.shared, front = browser.current
        let tabs = [p.from, p.to].map { browser.newTab($0) }
        tabs.forEach { $0.web.configuration.userContentController.addUserScript(SecretHandover.frames) }   // before the page arrives
        if let front { browser.current = front }
        defer { tabs.forEach { browser.close($0.id) } }
        for t in tabs {
            if t.web.frame.isEmpty { t.web.setFrameSize(NSSize(width: 1280, height: 840)) }
            await settle(t.web)
        }
        let r = await SecretHandover.move(p, from: tabs[0].web, to: tabs[1].web) { await self.run($0, $1, in: $2) }
        log(r.result)
        guard r.result == "ok" else { return no(r.result, r.side) }
        // The page needs a moment to send what was saved before its tab goes.
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        await settle(tabs[1].web)
        return ["ok": true, "result": "ok"]
    }
}
