// Deploy Center — notices a code or verification page in the built-in browser (two-factor, e-mail code, "verify you are
// human") on the sign-in sites, brings that tab to the front and tells the person. It only reads the page's title and
// the first lines of its text, and never types a code or answers a check: the person does that themselves.

import Foundation
import WebKit
import AppKit

@MainActor enum VerificationWatch {
    private static var lastTold: [String: Date] = [:]
    private static let hosts = ["claude.ai", "anthropic.com", "chatgpt.com", "openai.com"]
    private static let words = ["verification code", "verify your email", "check your email", "enter the code", "one-time code",
                                "two-factor", "2-step", "authenticator app", "verify you are human", "just a moment", "captcha",
                                "bestätigungscode", "verifizierungscode", "code eingeben", "zwei-faktor", "bestätigen sie, dass sie ein mensch",
                                "prüfen sie ihre e-mail", "einen moment"]

    /// True for a page that asks for a code or a human check: a code field, or one of the known phrases in the title or first lines.
    /// The phrases count only on sign-in and check pages (by path) or on a bot-check title; on any other page the text may be a chat title.
    nonisolated static func looksLikeCheck(_ text: String, codeField: Bool, path: String = "/login") -> Bool {
        if codeField { return true }
        let t = text.lowercased()
        let p = path.lowercased()
        if ["/login", "/auth", "/verify", "/challenge", "/signin", "/sign-in", "/log-in"].contains(where: { p.hasPrefix($0) }) {
            return words.contains { t.contains($0) }
        }
        return ["just a moment", "verify you are human", "einen moment"].contains { t.hasPrefix($0) }
    }

    /// After a page load in a visible tab. `front` selects that tab; the window is raised here.
    static func pageLoaded(_ web: WKWebView, front: @escaping () -> Void) {
        guard let host = web.url?.host, hosts.contains(where: { WebPolicy.under(host, $0) }) else { return }
        Task { @MainActor in
            let js = "return JSON.stringify({text: document.title + ' ' + (document.body ? document.body.innerText.slice(0, 500) : ''), code: !!document.querySelector('input[autocomplete=\"one-time-code\"]')})"
            guard let raw = (try? await web.callAsyncJavaScript(js, contentWorld: .page)) as? String,
                  let d = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  looksLikeCheck(o["text"] as? String ?? "", codeField: o["code"] as? Bool ?? false, path: web.url?.path ?? "") else { return }
            // Once per site in ten minutes, so a page that reloads itself does not pull the window forward again and again.
            if let t = lastTold[host], Date().timeIntervalSince(t) < 600 { return }
            lastTold[host] = Date()
            front()
            web.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            Notify.remind(L("A check needs you", "Eine Prüfung braucht dich"),
                          L("\(host) asks for a code or a human check. Do it yourself in the browser; Deploy Center never types codes or solves captchas.",
                            "\(host) will einen Code oder eine Prüfung. Bitte selbst im Browser erledigen; Deploy Center tippt nie Codes und löst keine Captchas."))
        }
    }
}
