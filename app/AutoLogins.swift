// Deploy Center — the automatic sign-in. Off until the person chooses sites in the overview (one Touch ID for the whole choice).
// On those hosts Deploy Center fills in the stored login, presses the page's one sign-in button and does it again when the
// sign-in has run out; sessions may read, click and type there without a question. The choice lives in the keychain
// (KeychainLogins.automatic). What stays with the person: a second factor, a CAPTCHA, a refused password (never tried twice),
// forms that make an account or change a password, and clicks that look like delete, pay, send or publish.
// Every use is a line in logins.log: time, host, what, session. Never a value.

import SwiftUI
import AppKit
import WebKit

enum AutoLogins {
    /// Sites the setup leaves out unless the person ticks them: bank, payment, money, e-mail.
    static func isDelicate(_ host: String) -> Bool {
        host.range(of: "bank|sparkasse|sparda|comdirect|consors|n26|revolut|wise\\.com|paypal|stripe|klarna|sumup|mollie|adyen|visa|mastercard|amex|"
                   + "americanexpress|pay\\b|broker|trade|depot|coinbase|binance|kraken|bitpanda|crypto|wallet|elster|mail|outlook|live\\.com|"
                   + "gmx|web\\.de|t-online|proton|icloud|apple\\.com|google\\.|yahoo|microsoft", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Logins that can be automatic at all: hosts a session may use.
    static func possible(_ logins: [SavedLogin]) -> [SavedLogin] { logins.filter { SessionAccess.target("https://" + $0.host)?.host == $0.host } }

    /// What is ticked at first: the first login of every one of the person's `own` apps that is not delicate. An imported CSV holds
    /// every site they use; those stay unticked.
    static func preselection(_ logins: [SavedLogin], own: Set<String>) -> Set<SavedLogin> {
        var hosts: Set<String> = []
        return Set(possible(logins).filter { own.contains($0.host) && !isDelicate($0.host) && hosts.insert($0.host).inserted })
    }

    /// Ticks or unticks one login; a host has at most one.
    static func toggled(_ l: SavedLogin, _ on: Bool, in chosen: Set<SavedLogin>) -> Set<SavedLogin> {
        let rest = chosen.filter { on ? $0.host != l.host : $0 != l }
        return on ? rest.union([l]) : rest
    }

    // MARK: log

    static var logFile: URL { AppDirs.support.appendingPathComponent("logins.log") }

    static func log(_ host: String, _ what: String, session: String, file: URL? = nil, now: Date = Date()) {
        let f = file ?? logFile, line = Data([ISO8601DateFormatter().string(from: now), host, what, session].joined(separator: "\t").appending("\n").utf8)
        if let h = try? FileHandle(forWritingTo: f) {
            defer { try? h.close() }
            _ = try? h.seekToEnd(); try? h.write(contentsOf: line)
        } else {
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: f.path, contents: line, attributes: [.posixPermissions: 0o600])
        }
    }

    // MARK: the script

    /// Looks at the sign-in form; with `go` it presses its button. Answers what the page asks for: password | user | none, or why
    /// this is for the person: code, captcha, new-password (an account or a password change), no-button, host. One form, one
    /// password field, one button with a plain sign-in word, and it must send to this very site.
    static let submit = SessionAccess.common + """
    const label = /^(sign ?in|log ?in|log ?on|continue|next|submit|anmelden|einloggen|weiter|fortfahren|absenden)$/i;
    const clean = s => norm(s).replace(/^[^\\p{L}]+|[^\\p{L}]+$/gu, '');
    const words = e => [e.innerText, e.tagName === 'INPUT' ? e.value : '', e.getAttribute('aria-label')].map(clean).filter(Boolean);
    const codes = inputs.filter(e => /one-time-code/i.test(e.autocomplete || '') || names(e).some(n => /otp|one.?time|2fa|mfa|totp|passcode|verif|bestätigungscode|sicherheitscode|^code$/i.test(n)));
    if ([...document.querySelectorAll('iframe')].some(f => /recaptcha|hcaptcha|challenges\\.cloudflare|arkoselabs/i.test(f.src) && vis(f) && f.getBoundingClientRect().height > 60)) return {result: 'captcha'};
    const pw = [...document.querySelectorAll('input[type=password]')].filter(e => !e.disabled && !e.readOnly && shown(e));
    // An optional code field next to the password is for those who have a second factor; the site says when it wants one.
    if (codes.some(e => e.required || !pw.length)) return {result: 'code'};
    if (pw.length > 1 || pw.some(e => /new-password/i.test(e.autocomplete || ''))) return {result: 'new-password'};
    const field = pw[0] || inputs.filter(e => /^(text|email|tel|)$/.test(e.type) && /user|mail|login|email/i.test((e.name || '') + (e.id || '') + (e.autocomplete || '') + (e.type || '')))[0];
    if (!field) return {result: 'none'};
    const buttons = box => [...box.querySelectorAll('button,input[type=submit],input[type=button],[role=button]')].filter(e => vis(e) && words(e).some(w => label.test(w)));
    let hits = field.form ? buttons(field.form) : [];
    if (!field.form) for (let box = field.parentElement; box && !hits.length; box = box.parentElement) hits = buttons(box);
    if (hits.length !== 1) return {result: pw.length ? 'no-button' : 'none'};
    const away = (e, a) => e && e.hasAttribute(a) && new URL(e.getAttribute(a) || location.href, location.href).origin !== location.origin;
    if (away(field.form, 'action') || away(hits[0], 'formaction')) return {result: 'host'};
    if (go) { if (hits[0].disabled) return {result: 'no-button'}; hits[0].click(); }
    return {result: pw.length ? 'password' : 'user', code: codes.length > 0};
    """

    /// Whether the site keeps a sign-in in its local storage (Supabase without cookies). Only yes or no, never the value.
    static let inStorage = "return Object.keys(localStorage).some(k => /^sb-.+-auth-token$/.test(k) && !!localStorage.getItem(k))"

    /// A page in a tab nobody sees gets no animation frames, and React shows streamed parts (a form, say) only in one.
    static let framesWhileHidden = """
    (() => { const frame = window.requestAnimationFrame.bind(window);
      window.requestAnimationFrame = f => document.hidden ? setTimeout(() => f(performance.now()), 16) : frame(f); })();
    """

    /// Why the automatic sign-in stopped, for the person; nil when there is nothing to do for them.
    static func todo(_ result: String) -> String? {
        switch result {
        case "code": return L("needs your second factor", "braucht deinen zweiten Faktor")
        case "rejected-code": return L("did not accept the login: the stored password is wrong, or it wants your second factor", "hat den Zugang nicht angenommen: Das hinterlegte Passwort ist falsch, oder dein zweiter Faktor fehlt")
        case "passkey": return L(SessionAccess.passkeyTodo.en, SessionAccess.passkeyTodo.de)
        case "captcha": return L("shows a CAPTCHA", "zeigt ein CAPTCHA")
        case "rejected": return L("did not accept the login; check the stored password", "hat den Zugang nicht angenommen; prüfe das hinterlegte Passwort")
        case "new-password", "no-button", "host": return L("has a sign-in form only you can use", "hat ein Anmeldeformular, das nur du bedienen kannst")
        default: return nil
        }
    }
}

// MARK: - the choice

/// Which sites Deploy Center signs in to by itself. Saving asks for Touch ID once.
struct AutoLoginSetup: View {
    let done: (String?) -> Void
    @State private var logins: [SavedLogin] = []
    @State private var chosen: Set<SavedLogin> = []
    @State private var on = false
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Automatic sign-in", "Automatisch anmelden")).font(.headline)
            Text(L("On the ticked sites Deploy Center signs in by itself, without Touch ID, and again when the sign-in has run out. Claude sessions may read, click and type there without asking you. Delete, pay, send and publish are still asked, recognised by the button's words.",
                   "Auf den angehakten Seiten meldet sich Deploy Center selbst an, ohne Touch ID, und wieder, wenn die Anmeldung abgelaufen ist. Claude-Sessions dürfen dort ohne Rückfrage lesen, klicken und tippen. Löschen, Bezahlen, Senden und Veröffentlichen wird weiter gefragt, erkannt am Text des Knopfs."))
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text(L("The price: any program running as you can use these sites through Deploy Center, and a session misled by a page's text could act there. Passwords never go to sessions. Leave out bank, payment and e-mail.",
                   "Der Preis: Jedes Programm, das unter deinem Benutzer läuft, kann diese Seiten über Deploy Center nutzen, und eine von einem Seitentext getäuschte Session könnte dort handeln. Passwörter gehen nie an Sessions. Lass Bank, Zahlungsdienste und E-Mail weg."))
                .font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
            if logins.isEmpty {
                Text(L("No logins stored yet. Import the CSV from Chrome or the Passwords app first, or store one by hand.",
                       "Noch keine Zugänge hinterlegt. Importiere zuerst die CSV aus Chrome oder der Passwörter-App oder hinterlege einen von Hand.")).font(.callout)
            }
            List(logins) { l in
                Toggle(isOn: Binding(get: { chosen.contains(l) }, set: { chosen = AutoLogins.toggled(l, $0, in: chosen) })) {
                    HStack {
                        Text(verbatim: Demo.mask(l.host))
                        Text(verbatim: Demo.mask(l.user)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                if on { Button(L("Turn off", "Ausschalten")) { save([]) } }
                Spacer()
                Button(L("Cancel", "Abbrechen")) { done(nil) }.keyboardShortcut(.cancelAction)
                Button(L("Use these \(chosen.count) sites", "Diese \(chosen.count) Seiten übernehmen")) { save(chosen) }.disabled(chosen.isEmpty)
            }
            .disabled(busy)
        }
        .padding(16).frame(width: 560, height: 520)
        .task {
            let store = BrowserLogins.store
            if store.needsReindex { _ = await store.reindex(reason: L("Show the logins you saved", "Deine gespeicherten Zugänge anzeigen")) }
            let own = LoginsOverview.shared.ownHosts
            // the person's own apps first
            logins = AutoLogins.possible(store.list()).sorted { (own.contains($0.host) ? 0 : 1, $0.host, $0.user) < (own.contains($1.host) ? 0 : 1, $1.host, $1.user) }
            let now = Set(store.automatic())
            on = !now.isEmpty
            chosen = on ? now : AutoLogins.preselection(logins, own: own)
        }
    }

    private func save(_ new: Set<SavedLogin>) {
        busy = true
        Task {
            let error = await BrowserLogins.store.setAutomatic(Array(new), reason: L("Let Deploy Center sign in by itself on \(new.count) sites", "Deploy Center auf \(new.count) Seiten selbst anmelden lassen"))
            busy = false
            if error == nil { new.forEach { SessionLogins.shared.unstick($0.host) } }
            let n = BrowserLogins.store.automatic().count
            done(error ?? (n == 0 ? L("Automatic sign-in is off.", "Automatisches Anmelden ist aus.") : L("Automatic sign-in is on for \(n) sites.", "Automatisches Anmelden ist für \(n) Seiten an.")))
        }
    }
}
