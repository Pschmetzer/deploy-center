// Deploy Center — its own Claude browser: claude.ai/code in a window, one tab per Claude account, sharing the cookie
// store CloudCleaner uses (one WKWebsiteDataStore per account id). The person signs in there themselves; Deploy Center
// keeps no password or token of its own (nothing is typed into a page by itself; logins the person saved in the
// keychain for the built-in browser are filled in only on a click, see BrowserCredentials.swift).
//
// ClaudeBridge lets the CLI steer it: `deploys claude …` drops a request into ~/.config/deploys/claude-browser/inbox
// (only processes of this user can write there) and reads the answer from outbox. Commands: status, list, archive <id>,
// open [<id>], cleanup [--test]. Archive only ever clicks "Archive"; nothing is deleted, nothing is typed into a page.
// The `login-…` commands of `deploys logins` come the same way and are answered by SessionLogins.swift, after the person's yes.
// A Cloudflare or "verify you are human" page is reported, never answered.

import SwiftUI
import AppKit
import WebKit

/// The host rule the app's web views share: the domain itself or a host below it.
enum WebPolicy {
    static func under(_ host: String, _ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
}

// MARK: - window

@MainActor final class ClaudeBrowser: ObservableObject {
    static let shared = ClaudeBrowser()
    @Published var account: String?
    @Published var composing = false
    private var window: NSWindow?
    private var closing: NSObjectProtocol?
    private var views: [String: WKWebView] = [:]
    private var shown: [String: String] = [:]   // the session `page` loaded last, per account
    private lazy var nav: ClaudeBrowserNav = {
        let n = ClaudeBrowserNav()
        n.finished = { [weak self] web in Task { @MainActor in self?.check(web) } }
        return n
    }()

    /// After each page load: is this tab signed in to its own account? Marks the cleaner's state, so a sign-in here
    /// is enough for the hourly cleanup and `deploys claude`.
    func check(_ web: WKWebView) {
        guard let id = views.first(where: { $0.value === web })?.key else { return }
        VerificationWatch.pageLoaded(web) { [weak self] in self?.account = id; self?.open(account: id) }
        Task { @MainActor in
            let who = await HiddenPage.account(in: web)
            CloudCleaner.shared.markSeen(id, account: who)
        }
    }

    var accounts: [DesktopSessionsSnapshot.ClaudeAccount] { CloudCleaner.shared.accounts }

    /// The account's web view, made once and kept while the window is open (switching tabs keeps each page).
    func view(_ id: String) -> WKWebView? {
        if let v = views[id] { return v }
        guard let store = CloudCleaner.store(id) else { return nil }
        let c = WKWebViewConfiguration(); c.websiteDataStore = store
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = nav; v.uiDelegate = nav
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: URL(string: "https://claude.ai/code")!))
        views[id] = v
        return v
    }

    /// Opens the window (at a session when given), for the account given or the one shown last.
    func open(account id: String? = nil, session: String? = nil) {
        if let id, accounts.contains(where: { $0.id.lowercased() == id.lowercased() }) { account = accounts.first { $0.id.lowercased() == id.lowercased() }?.id }
        if account == nil { account = accounts.first(where: { CloudCleaner.shared.signedIn($0.id) })?.id ?? accounts.first?.id }
        if let s = session, s.range(of: "^session_[A-Za-z0-9]+$", options: .regularExpression) != nil, let a = account, let v = view(a) {
            v.load(URLRequest(url: URL(string: "https://claude.ai/code/" + s)!))
        }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = L("Claude browser", "Claude-Browser")
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("ClaudeBrowser")
            w.setFixedHosting(NSHostingView(rootView: ClaudeBrowserView()), min: NSSize(width: 720, height: 480))
            if w.frame.origin == .zero { w.center() }
            window = w
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { ClaudeBrowser.shared.release() }
            }
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The page of one cloud session for another window of the app (All Sessions): the account's own web view, so it is signed in
    /// as soon as the person signed in there once.
    func page(account id: String, session: String) -> WKWebView? {
        guard session.range(of: "^session_[A-Za-z0-9]+$", options: .regularExpression) != nil, let v = view(id) else { return nil }
        if Self.mustLoad(session, shown: shown[id], now: v.url) { shown[id] = session; v.load(URLRequest(url: URL(string: "https://claude.ai/code/" + session)!)) }
        return v
    }

    /// Whether `page` has to load the session: a new choice, or the account's web view (shared with the Claude browser) is on
    /// another session by now, where a message would go to the wrong one. Any other address stays: a sign-in page must not be
    /// loaded away under the person's hands. Pure.
    nonisolated static func mustLoad(_ session: String, shown: String?, now: URL?) -> Bool {
        if shown != session { return true }
        guard let now, now.host?.lowercased() == "claude.ai",
              let other = now.pathComponents.first(where: { $0.hasPrefix("session_") }) else { return false }
        return other != session
    }

    /// The window closed: its web views and their processes go. The sign-in stays in each account's cookie store.
    private func release() {
        if let t = closing { NotificationCenter.default.removeObserver(t); closing = nil }
        views.values.forEach { $0.stopLoading(); $0.removeFromSuperview() }
        views = [:]; shown = [:]
        window?.contentView = nil
        window = nil
    }

    /// Drops one account's web view (before its cookie store is removed: a store still in use cannot be deleted).
    func closeView(_ id: String) {
        shown[id] = nil
        guard let v = views.removeValue(forKey: id) else { return }
        v.stopLoading(); v.removeFromSuperview()
    }

    func reload() { if let a = account { views[a]?.reload() } }
    func home() { if let a = account { views[a]?.load(URLRequest(url: URL(string: "https://claude.ai/code")!)) } }
    func back() { if let a = account { views[a]?.goBack() } }
    func forward() { if let a = account { views[a]?.goForward() } }
}

/// Keeps the visible browser on claude.ai and its sign-in pages; anything else opens in the default browser.
final class ClaudeBrowserNav: WebPageDelegate {
    var finished: ((WKWebView) -> Void)?
    override func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished?(webView) }
    static func allowed(_ u: URL?) -> Bool {
        guard let h = u?.host?.lowercased() else { return true }
        return WebPolicy.under(h, "claude.ai") || WebPolicy.under(h, "anthropic.com")
            || h == "accounts.google.com" || h == "appleid.apple.com" || h.hasSuffix(".cloudflare.com") || h == "challenges.cloudflare.com"
    }
    override func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload && Self.allowed(action.request.url) { return .download }
        guard action.targetFrame?.isMainFrame ?? true else { return .allow }
        if Self.allowed(action.request.url) { return .allow }
        // Only a click goes on to the default browser: a redirect or a script does not.
        if action.navigationType == .linkActivated, let u = action.request.url { await MainActor.run { SafeLink.open(u) } }
        return .cancel
    }
    override func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                          windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url {
            if Self.allowed(u) { webView.load(URLRequest(url: u)) } else { SafeLink.open(u) }
        }
        return nil
    }
}

struct ClaudeBrowserWeb: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> NSView { let c = NSView(); attach(c); return c }
    func updateNSView(_ c: NSView, context: Context) { if view.superview !== c { attach(c) } }
    private func attach(_ c: NSView) {
        c.subviews.forEach { $0.removeFromSuperview() }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: c.leadingAnchor), view.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                                     view.topAnchor.constraint(equalTo: c.topAnchor), view.bottomAnchor.constraint(equalTo: c.bottomAnchor)])
    }
}

struct ClaudeBrowserView: View {
    @ObservedObject var browser = ClaudeBrowser.shared
    @ObservedObject var cleaner = CloudCleaner.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { browser.back() } label: { Image(systemName: "chevron.left") }.help(L("Back", "Zurück"))
                    .accessibilityLabel(L("Back", "Zurück"))
                Button { browser.forward() } label: { Image(systemName: "chevron.right") }.help(L("Forward", "Vor"))
                    .accessibilityLabel(L("Forward", "Vor"))
                Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.help(L("Reload", "Neu laden"))
                    .accessibilityLabel(L("Reload", "Neu laden"))
                Button { browser.home() } label: { Image(systemName: "house") }.help(L("Claude Code sessions", "Claude-Code-Sitzungen"))
                    .accessibilityLabel(L("Claude Code sessions", "Claude-Code-Sitzungen"))
                Button(L("New session …", "Neue Sitzung …")) { browser.composing = true }
                    .help(L("New cloud session: project, account and several tasks at once", "Neue Cloud-Sitzung: Projekt, Konto und mehrere Aufgaben auf einmal"))
                if browser.accounts.count > 1 {
                    Picker(L("Account", "Konto"), selection: Binding(get: { browser.account ?? "" }, set: { browser.account = $0; if let v = browser.view($0) { browser.check(v) } })) {
                        ForEach(browser.accounts) { a in Text(Demo.mask(a.label)).tag(a.id) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                }
                if let a = browser.account {
                    Text(cleaner.signedIn(a) ? L("signed in", "angemeldet") : (cleaner.state.accounts[a]?.lastError ?? L("not signed in: sign in below (“Continue with email”)", "nicht angemeldet: unten anmelden („Mit E-Mail fortfahren“)")))
                        .font(.caption).foregroundStyle(cleaner.signedIn(a) ? Color.successText : Color.secondary).lineLimit(1)
                }
                Spacer()
                if cleaner.running != nil { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Text(L("\(cleaner.archivedLastWeek) archived (7 days)", "\(cleaner.archivedLastWeek) archiviert (7 Tage)"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("Clean up now", "Jetzt aufräumen")) { Task { await cleaner.runAll(test: false) } }
                    .disabled(cleaner.busy)
                Button(L("Test run", "Testlauf")) { Task { await cleaner.runAll(test: true) } }
                    .disabled(cleaner.busy)
            }
            .controlSize(.small)
            .padding(8)
            BrowserStatusRows(web: browser.account.flatMap { browser.view($0) })
            Divider()
            if let a = browser.account, let v = browser.view(a) {
                ClaudeBrowserWeb(view: v).id(a)
            } else {
                VStack(spacing: 8) {
                    Text(L("No Claude account found", "Kein Claude-Konto gefunden")).font(.headline)
                    Text(L("Sign in to the Claude app once; Deploy Center reads its accounts from there.",
                           "Einmal in der Claude-App anmelden; Deploy Center liest die Konten von dort."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .sheet(isPresented: $browser.composing) { NewCloudSessionView() }
    }
}

// MARK: - CLI bridge

/// Watches ~/.config/deploys/claude-browser/inbox for requests from `deploys claude` and answers in outbox.
@MainActor final class ClaudeBridge {
    static let shared = ClaudeBridge()
    static var dir: URL { QuitApps.configDir.appendingPathComponent("claude-browser") }
    static var inbox: URL { dir.appendingPathComponent("inbox") }
    static var outbox: URL { dir.appendingPathComponent("outbox") }
    private var watch: DispatchSourceFileSystemObject?
    private var busy: Set<String> = []

    func start() {
        guard watch == nil else { return }
        let fm = FileManager.default
        for d in [Self.inbox, Self.outbox] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // Woken by a change in the inbox instead of looking every 2 seconds.
        let fd = open(Self.inbox.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        w.setEventHandler { Task { @MainActor in ClaudeBridge.shared.poll() } }
        w.setCancelHandler { close(fd) }
        w.resume()
        watch = w
        poll()
    }

    private func poll() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Self.inbox, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "json" {
            let id = f.deletingPathExtension().lastPathComponent
            guard id.range(of: "^[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil, !busy.contains(id) else { try? fm.removeItem(at: f); continue }
            guard let d = try? Data(contentsOf: f), let req = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                // Answer, so `deploys claude` does not wait for its timeout.
                try? fm.removeItem(at: f); Self.write(id, ["error": "the request could not be read"]); continue
            }
            try? fm.removeItem(at: f)
            busy.insert(id)
            Task { @MainActor in
                let answer = await self.handle(req)
                self.busy.remove(id)
                Self.write(id, answer)
            }
        }
    }

    /// Answers (session titles) nobody picked up within an hour go.
    static func removeOldAnswers(in dir: URL, now: Date = Date()) {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(m) > 3_600 else { continue }
            try? fm.removeItem(at: f)
        }
    }

    private static func write(_ id: String, _ answer: [String: Any]) {
        removeOldAnswers(in: outbox)
        guard let d = try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys]) else { return }
        let tmp = outbox.appendingPathComponent(id + ".tmp"), out = outbox.appendingPathComponent(id + ".json")
        try? d.write(to: tmp, options: .atomic)
        try? FileManager.default.moveItem(at: tmp, to: out)
    }

    private func account(_ req: [String: Any]) -> String? {
        let all = CloudCleaner.shared.accounts
        if let want = (req["account"] as? String)?.lowercased(), !want.isEmpty {
            return all.first { $0.id.lowercased() == want || $0.label.lowercased() == want }?.id
        }
        return all.first { CloudCleaner.shared.signedIn($0.id) }?.id
    }

    /// `cleanup`'s answer: not ok when nothing happened because pull requests could not be checked. Pure.
    static func cleanupAnswer(_ entries: [[String: String]], problem: String?) -> [String: Any] {
        guard let problem else { return ["ok": true, "entries": entries] }
        return entries.isEmpty ? ["ok": false, "error": problem] : ["ok": true, "entries": entries, "warning": problem]
    }

    func handle(_ req: [String: Any]) async -> [String: Any] {
        if let answer = await SessionLogins.shared.handle(req) { return answer }
        let cleaner = CloudCleaner.shared
        if cleaner.accounts.isEmpty { await DesktopSessionsMonitor.shared.refresh() }
        switch req["cmd"] as? String ?? "" {
        case "status":
            let accts: [[String: Any]] = cleaner.accounts.map { a in
                let s = cleaner.state.accounts[a.id]
                var o: [String: Any] = ["id": a.id, "label": a.label, "signedIn": s?.signedIn ?? false, "waiting": s?.waiting ?? 0]
                if let r = s?.lastRun { o["lastRun"] = Int(r) }
                if let e = s?.lastError { o["lastError"] = e }
                return o
            }
            var o: [String: Any] = ["ok": true, "accounts": accts, "archivedLastWeek": cleaner.archivedLastWeek, "autoClean": CloudCleaner.on]
            if let r = cleaner.running { o["running"] = r }
            return o
        case "open":
            // A label or an id: resolved the way list and archive do; an unknown account is refused, not replaced by another.
            var openID: String?
            if let want = req["account"] as? String, !want.isEmpty {
                guard let id = account(req) else { return ["ok": false, "error": "no such account: \(want)"] }
                openID = id
            }
            ClaudeBrowser.shared.open(account: openID, session: req["session"] as? String)
            return ["ok": true]
        case "cleanup":
            guard !cleaner.busy else { return ["ok": false, "error": "a cleanup is running already"] }
            // The entries of this run itself: the journal is capped, so its count does not grow once it is full.
            let test = (req["test"] as? Bool) ?? false
            let made: [CloudCleanerJournalEntry]
            if let want = req["account"] as? String, !want.isEmpty {
                guard let id = account(req), cleaner.signedIn(id) else { return ["ok": false, "error": "no signed-in account: \(want)"] }
                made = await cleaner.runOne(id, test: test)
            } else { made = await cleaner.runAll(test: test) }
            if !test && cleaner.cliFailed { return ["ok": false, "error": "pull requests could not be checked (gh); nothing was archived"] }
            let new = made.map { ["session": $0.session, "title": $0.title, "action": $0.action] }
            return Self.cleanupAnswer(new, problem: cleaner.prProblem)
        case "list":
            guard let id = account(req), cleaner.signedIn(id) else { return ["ok": false, "error": "no signed-in account: deploys claude open, then sign in"] }
            guard let scan = await cleaner.scanOnly(id) else { return ["ok": false, "error": cleaner.state.accounts[id]?.lastError ?? "the page could not be read"] }
            return ["ok": true, "account": id, "rows": scan.rows.map { ["id": $0.id, "title": $0.title, "status": $0.lines.dropFirst().joined(separator: " · "), "finished": $0.finished] }]
        case "archive":
            guard let s = req["session"] as? String, s.range(of: "^session_[A-Za-z0-9]+$", options: .regularExpression) != nil else {
                return ["ok": false, "error": "not a cloud session id"]
            }
            guard let id = account(req), cleaner.signedIn(id) else { return ["ok": false, "error": "no signed-in account: deploys claude open, then sign in"] }
            let res = await cleaner.archiveOne(id, session: s)
            return ["ok": res == "archived", "result": res]
        default:
            return ["ok": false, "error": "unknown command"]
        }
    }
}
