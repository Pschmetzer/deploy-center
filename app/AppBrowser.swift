// Deploy Center — the built-in browser: tabs, an address bar, quick links to Claude and ChatGPT, and next to the page a
// panel for Claude's sessions (BrowserSessions.swift). Sign-ins stay: claude.ai tabs use the cookie store of that Claude
// account (the one the Claude browser and the cloud cleaner use), every other tab one store of this browser. The person
// signs in themselves; Deploy Center never keeps a password or token of its own. Logins the person saves live only in the
// macOS keychain (BrowserCredentials.swift) and are filled in on a click, after Touch ID, never submitted. From a chatgpt.com tab the open
// conversation can be handed to Claude (ChatGPTHandover.swift): the page's text is read, only on that click.
// A "verify you are human" page is left to the person.

import SwiftUI
import AppKit
import WebKit
import Combine
import UniformTypeIdentifiers

/// One tab: its web view and what the tab bar and the address bar show.
@MainActor final class BrowserTab: ObservableObject, Identifiable {
    let id = UUID()
    /// The Claude account whose cookie store the tab uses; nil: the browser's own store.
    let account: String?
    let web: WKWebView
    @Published var title = ""
    @Published var url: URL?
    @Published var loading = false
    /// Which plain cookie store the tab was made with (BrowserGitHub.swift); a tab is only reused for the same one.
    var storeKey = ""
    /// A sign-in, key wait or handover is at work in it: BrowserPark.swift leaves it loaded.
    var keep = false
    private var watch: Set<AnyCancellable> = []

    init(web: WKWebView, account: String?) {
        self.web = web
        self.account = account
        web.publisher(for: \.title).sink { [weak self] t in self?.title = t ?? "" }.store(in: &watch)
        web.publisher(for: \.url).sink { [weak self] u in self?.url = u }.store(in: &watch)
        web.publisher(for: \.isLoading).sink { [weak self] l in self?.loading = l }.store(in: &watch)
    }

    var label: String { title.isEmpty ? (url?.host ?? L("New tab", "Neuer Tab")) : title }
}

extension WKWebsiteDataStore {
    /// The cookies on disk too: until a page or this fetch has loaded the store, `allCookies()` alone returns none.
    func loadedCookies() async -> [HTTPCookie] {
        _ = await dataRecords(ofTypes: [WKWebsiteDataTypeCookies])
        return await httpCookieStore.allCookies()
    }
}

@MainActor final class AppBrowser: ObservableObject {
    static let shared = AppBrowser()
    nonisolated static let chatGPT = URL(string: "https://chatgpt.com/")!
    nonisolated static let claude = URL(string: "https://claude.ai/new")!
    nonisolated static let claudeCode = URL(string: "https://claude.ai/code")!
    static let folderKey = "chatgptHandoverFolder"
    /// The cookie store of the tabs that belong to no Claude account.
    static let storeID = UUID(uuidString: "6F1C2C3E-9A57-4D0B-8E2D-C4A7B1D90F52")!
    /// Held for as long as the app runs: cookies without an end date are gone once nothing holds the store.
    static let store = WKWebsiteDataStore(forIdentifier: storeID)

    @Published var tabs: [BrowserTab] = []
    @Published var current: UUID?
    @Published var account: String?
    @Published var note: String?
    @Published var threads: [CodexThreads.Entry] = []
    @Published var threadsLoaded = false
    var window: NSWindow?
    /// Tabs dropped to save memory, and the timer for it (BrowserPark.swift).
    var parked: [Parked] = []
    var parkedCurrent: UUID?
    var releasing: Task<Void, Never>?
    private lazy var nav = BrowserNav(self)

    var tab: BrowserTab? { tabs.first { $0.id == current } }

    /// Counts up with each ⌘L; the address bar takes the focus and marks its text.
    @Published private(set) var addressAsked = 0

    /// A key of the browser's own window (BrowserWindow).
    func perform(_ key: BrowserKey, in window: NSWindow) {
        switch key {
        case .closeTab:
            // As in Safari, the window goes with its last tab.
            if let current { close(current) }
            if tabs.isEmpty { window.performClose(nil) }
        case .reload: tab?.web.reload()
        case .address:
            window.makeFirstResponder(nil)   // out of the web page first, else the address bar cannot take the focus
            DispatchQueue.main.async { self.addressAsked += 1 }
        }
    }

    /// What the address bar's text means: an address, a host name, else a web search. Pure.
    nonisolated static func address(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let u = URL(string: t), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil { return u }
        if !t.contains(" "), t.contains("."), let u = URL(string: "https://" + t), u.host != nil { return u }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: t)]
        return c.url
    }

    nonisolated static func isClaude(_ u: URL?) -> Bool {
        guard let h = u?.host?.lowercased() else { return false }
        return WebPolicy.under(h, "claude.ai")
    }

    nonisolated static func isChatGPT(_ u: URL?) -> Bool {
        guard let h = u?.host?.lowercased() else { return false }
        return WebPolicy.under(h, "chatgpt.com")
    }

    private func signedInAccount() -> String? {
        if let account { return account }
        let all = CloudCleaner.shared.accounts
        return all.first(where: { CloudCleaner.shared.signedIn($0.id) })?.id ?? all.first?.id
    }

    static let agent = "Version/18.0 Safari/605.1.15"
    /// Tabs of a connected credit account (BalanceConnect.swift): this and the account's id.
    static let balanceKey = "balance:"

    /// A tab with a cookie store of its own.
    func newTab(_ url: URL, store: WKWebsiteDataStore, key: String) -> BrowserTab {
        let c = WKWebViewConfiguration(); c.websiteDataStore = store
        let t = BrowserTab(web: makeWeb(c, claude: false), account: nil)
        t.storeKey = key
        t.web.load(URLRequest(url: url))
        tabs.append(t); current = t.id
        return t
    }

    func makeWeb(_ configuration: WKWebViewConfiguration, claude: Bool) -> WKWebView {
        // Without a browser name in the user agent chatgpt.com can answer "unsupported browser". claude.ai tabs keep the
        // default one: they share their cookie store with the Claude browser and the cleaner, so they look like them.
        if !claude { configuration.applicationNameForUserAgent = Self.agent }
        let v = WKWebView(frame: .zero, configuration: configuration)
        v.navigationDelegate = nav; v.uiDelegate = nav
        v.allowsBackForwardNavigationGestures = true
        return v
    }

    /// `script` runs in the page before its own.
    @discardableResult func newTab(_ url: URL = chatGPT, script: String? = nil) -> BrowserTab {
        let id = Self.isClaude(url) ? signedInAccount() : nil
        if id != nil, account == nil { account = id }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = id.flatMap { CloudCleaner.store($0) } ?? Self.plainStore(for: url)
        if let script { c.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        let t = BrowserTab(web: makeWeb(c, claude: id != nil), account: id)
        t.storeKey = Self.storeKey(url)
        t.web.load(URLRequest(url: url))
        tabs.append(t); current = t.id
        return t
    }

    /// A window the page opened (sign-in pop-ups need the one WebKit asks for, so the two can talk).
    func popup(_ configuration: WKWebViewConfiguration, from web: WKWebView) -> WKWebView {
        let id = tabs.first { $0.web === web }?.account
        let t = BrowserTab(web: makeWeb(configuration, claude: id != nil), account: id)
        t.storeKey = tabs.first { $0.web === web }?.storeKey ?? ""
        tabs.append(t); current = t.id
        return t.web
    }

    func close(_ id: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[i].web.stopLoading()
        tabs.remove(at: i)
        if current == id { current = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id }
    }

    /// Closes every tab that uses the account's cookie store (before the store is removed).
    func closeTabs(account id: String) {
        parked.removeAll { $0.account == id }
        for t in tabs where t.account == id { close(t.id) }
        if account == id { account = nil }
    }

    /// Closes every tab of one plain cookie store, dropped ones too.
    func closeTabs(storeKey key: String) {
        parked.removeAll { $0.storeKey == key }
        for t in tabs where t.storeKey == key { close(t.id) }
    }

    /// A quick link: the tab that already shows that place, else a new one.
    func show(_ url: URL) {
        let id = Self.isClaude(url) ? signedInAccount() : nil
        if let t = tabs.first(where: { $0.account == id && (id != nil || $0.storeKey == Self.storeKey(url)) && $0.url?.host == url.host && $0.url?.path == url.path }) { current = t.id; return }
        newTab(url)
    }

    func go(_ text: String) {
        guard let u = Self.address(text) else { return }
        // A sign-in link from a mail, pasted into the tab of a credit account, belongs to that account.
        if let t = tab, t.storeKey.hasPrefix(Self.balanceKey), !Self.isClaude(u) { t.web.load(URLRequest(url: u)); return }
        // A claude.ai address needs the account's store, another one must not get it.
        if let t = tab, (t.account != nil) == Self.isClaude(u), (HostBrowser.platform(t.url) != nil) == (HostBrowser.platform(u) != nil), t.account != nil || t.storeKey == Self.storeKey(u) { t.web.load(URLRequest(url: u)) } else { newTab(u) }
    }

    /// After a load on claude.ai: note whether that account is signed in there (the cleaner and `deploys claude` use it).
    func loaded(_ web: WKWebView) {
        VerificationWatch.pageLoaded(web) { [weak self] in if let t = self?.tabs.first(where: { $0.web === web }) { self?.current = t.id } }
        guard Self.isClaude(web.url), let id = tabs.first(where: { $0.web === web })?.account else { return }
        // Only a sign-in is noted: a tab on its way through the sign-in pages must not sign the account out.
        Task { @MainActor in if let who = await HiddenPage.account(in: web) { CloudCleaner.shared.markSeen(id, account: who) } }
    }

    /// The browser as the right half of the main window. A web view has one superview, so the own window closes then.
    @Published var docked = UserDefaults.standard.bool(forKey: "browserDocked") {
        didSet {
            UserDefaults.standard.set(docked, forKey: "browserDocked")
            if docked { restore() } else { scheduleRelease() }
        }
    }

    func toggleDock() {
        if docked { docked = false; return }
        window?.close(); window = nil
        restore()
        if tabs.isEmpty { newTab() }
        docked = true
    }

    func open(_ url: URL? = nil) {
        docked = false
        restore()
        if let url { show(url) } else if tabs.isEmpty { newTab() }
        if window == nil {
            let w = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "Browser"
            w.isReleasedWhenClosed = false
            w.setFixedHosting(NSHostingView(rootView: AppBrowserView()), min: NSSize(width: 820, height: 500))
            if !w.setFrameUsingName("AppBrowser") { w.center() }
            w.setFrameAutosaveName("AppBrowser")
            window = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { AppBrowser.shared.scheduleRelease() }
            }
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: hand over
    struct Page: Decodable {
        struct Message: Decodable { let role: String?; let text: String? }
        let title: String?
        let url: String?
        let messages: [Message]?
        let selection: String?
    }

    /// The conversation on the page; the selected text when the page's structure is not recognised.
    static let readScript = """
    (() => {
      const nodes = [...document.querySelectorAll('[data-message-author-role]')];
      return JSON.stringify({
        title: document.title, url: location.origin + location.pathname,
        messages: nodes.map(n => ({ role: n.getAttribute('data-message-author-role'), text: n.innerText })),
        selection: String(window.getSelection())
      });
    })()
    """

    /// What to hand over: the selected text when there is one, else the messages of the page. Pure.
    nonisolated static func messages(_ page: Page) -> [ChatGPTMessage] {
        let selected = (page.selection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Any selection is what the person chose to hand over; the conversation is never sent in its place.
        if !selected.isEmpty { return [ChatGPTMessage(role: "assistant", text: selected)] }
        return ChatGPTHandover.cleaned((page.messages ?? []).map { ChatGPTMessage(role: $0.role ?? "?", text: $0.text ?? "") })
    }

    func handOverPage() async {
        note = nil
        guard let web = tab?.web, Self.isChatGPT(web.url) else {
            note = L("Open a conversation on chatgpt.com first.", "Zuerst ein Gespräch auf chatgpt.com öffnen."); return
        }
        guard let json = try? await web.evaluateJavaScript(Self.readScript) as? String,
              let page = try? JSONDecoder().decode(Page.self, from: Data(json.utf8)) else {
            note = L("The page could not be read. Reload it and try again.", "Die Seite ließ sich nicht lesen. Neu laden und noch einmal versuchen."); return
        }
        let messages = Self.messages(page)
        guard !messages.isEmpty else {
            note = L("No conversation found. Open one, or select the text to hand over and click again.",
                     "Kein Gespräch gefunden. Eines öffnen, oder den Text markieren und noch einmal klicken."); return
        }
        let title = (page.title ?? "") == "ChatGPT" ? "" : (page.title ?? "")
        await deliver(title: title, source: page.url ?? "https://chatgpt.com/", folder: nil, messages: messages)
    }

    /// How many sessions the list asks for; "Load older" raises it.
    @Published var threadLimit = 40
    private var threadRequest = 0

    func loadThreads() async {
        threadRequest += 1
        let mine = threadRequest
        let list = await CodexThreads.list(limit: threadLimit)
        // An older request that answers late must not overwrite a newer, longer list.
        guard mine == threadRequest else { return }
        threads = list
        threadsLoaded = true
    }

    func loadOlderThreads() async {
        threadLimit += 40
        await loadThreads()
    }

    func handOver(_ t: CodexThreads.Entry) async {
        note = nil
        let messages = await CodexThreads.messages(t.id)
        guard !messages.isEmpty else {
            note = L("This session has no readable messages.", "Diese Sitzung hat keine lesbaren Nachrichten."); return
        }
        let cut = await CodexThreads.truncated(t.id)
        var source = L("Local session from ~/.codex", "Lokale Sitzung aus ~/.codex")
        let hint = L("Long session: only the newest \(CodexThreads.messageLimit) messages were taken over.",
                     "Lange Sitzung: nur die neuesten \(CodexThreads.messageLimit) Nachrichten wurden übernommen.")
        if cut { source += "\n\n" + hint }
        await deliver(title: CodexThreads.shortTitle(t.title), source: source, folder: t.cwd, messages: messages)
        if cut { note = note.map { $0 + " " + hint } ?? hint }
    }

    /// `codex archive <id>`, OpenAI's own command; only on a click.
    func archive(_ t: CodexThreads.Entry) async {
        note = nil
        guard let codex = await ClaudeEnv.find("codex", overrideKey: "codexCLIPath", candidates: ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]) else {
            note = L("The codex command was not found.", "Der Befehl codex wurde nicht gefunden."); return
        }
        let r = await ClaudeRun.run(codex, ["archive", t.id], timeout: 30)
        if !r.ok { note = L("Codex could not archive it.", "Codex konnte die Sitzung nicht archivieren.") }
        await loadThreads()
    }

    /// The folder to build in: the person picks it, which is also the go-ahead.
    private func chooseFolder(_ suggested: String?) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.message = L("Claude builds the handed-over session in this folder (in Terminal).", "Claude baut die übergebene Sitzung in diesem Ordner (im Terminal).")
        p.prompt = L("Start building here", "Hier bauen")
        if let s = suggested ?? UserDefaults.standard.string(forKey: Self.folderKey), !s.contains("/.codex/") {
            p.directoryURL = URL(fileURLWithPath: s, isDirectory: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return nil }
        UserDefaults.standard.set(u.path, forKey: Self.folderKey)
        return u
    }

    func deliver(title: String, source: String, folder: String?, messages: [ChatGPTMessage]) async {
        do {
            let brief = try ChatGPTHandover.prepare(title: title, source: source, messages: messages)
            let prompt = ChatGPTHandover.prompt(file: brief.path)
            guard let claude = await ClaudeEnv.find("claude", overrideKey: "claudeCLIPath",
                                                    candidates: [FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin/claude",
                                                                 "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]) else {
                ClaudeOpen.open(prompt: prompt)
                note = L("claude was not found: the prompt is ready in the Claude app, send it there.", "claude nicht gefunden: Der Prompt steht in der Claude-App bereit, dort absenden."); return
            }
            guard let dir = chooseFolder(folder) else {
                note = L("Saved as \(brief.lastPathComponent); not started.", "Als \(brief.lastPathComponent) gespeichert; nicht gestartet."); return
            }
            let name = brief.deletingPathExtension().lastPathComponent
            let promptFile = try ChatGPTHandover.write(prompt, name: name + ".prompt")
            let script = try ChatGPTHandover.write(ChatGPTHandover.script(folder: dir.path, claude: claude, promptFile: promptFile.path,
                                                                          briefDir: ChatGPTHandover.directory.path),
                                                   name: name + ".command", mode: 0o700)
            let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
            note = L("\(messages.count) message(s) handed over: Claude starts in Terminal.", "\(messages.count) Nachricht(en) übergeben: Claude startet im Terminal.")
        } catch {
            note = L("The handover failed: ", "Die Übergabe ist fehlgeschlagen: ") + error.localizedDescription
        }
    }
}

enum BrowserKey: Equatable {
    case closeTab, address, reload

    /// ⌘W, ⌘L, ⌘R with Command alone: ⇧⌘R and the like keep their own meaning. Pure.
    init?(characters: String?, modifiers: NSEvent.ModifierFlags) {
        guard modifiers.intersection([.command, .shift, .option, .control]) == .command else { return nil }
        switch characters?.lowercased() {
        case "w": self = .closeTab
        case "l": self = .address
        case "r": self = .reload
        default: return nil
        }
    }
}

/// The browser's own window: its keys count before the web page and before File → Close, which would close the
/// whole window. The docked browser is part of the main window and leaves that window's keys alone.
final class BrowserWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let key = BrowserKey(characters: event.characters, modifiers: event.modifierFlags) else { return super.performKeyEquivalent(with: event) }
        AppBrowser.shared.perform(key, in: self)
        return true
    }
}

/// http and https stay in the browser; a mail link goes to the mail program; nothing else starts an app.
final class BrowserNav: WebPageDelegate {
    private weak var browser: AppBrowser?
    init(_ browser: AppBrowser) { self.browser = browser; super.init() }

    nonisolated static func allowed(_ u: URL?) -> Bool {
        ["http", "https", "about", "blob", "data"].contains(u?.scheme?.lowercased() ?? "about")
    }
    override func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let own = ["data", "blob"].contains(action.request.url?.scheme?.lowercased() ?? "")
        // A data: or blob: file is the page's own content; a web address goes through the tab's rules first.
        if own && action.shouldPerformDownload { return .download }
        // A data: or blob: page as the whole tab is how a phishing page hides its address.
        if (action.targetFrame?.isMainFrame ?? true), own { return .cancel }
        // A Vercel or Render tab stays on the dashboards and their sign-in pages (HostBrowser.swift).
        if (action.targetFrame?.isMainFrame ?? true), await MainActor.run(body: { HostBrowser.blocks(webView, action.request.url) }) {
            if action.navigationType == .linkActivated, let u = action.request.url { await MainActor.run { SafeLink.open(u) } }
            return .cancel
        }
        if Self.allowed(action.request.url) { return action.shouldPerformDownload ? .download : .allow }
        if let u = action.request.url, u.scheme?.lowercased() == "mailto" { await MainActor.run { _ = NSWorkspace.shared.open(u) } }
        return .cancel
    }
    override func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak browser] in browser?.loaded(webView) }
    }
    override func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                          windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard Self.allowed(navigationAction.request.url) else { return nil }
        return MainActor.assumeIsolated { browser?.popup(configuration, from: webView) }
    }
    override func webViewDidClose(_ webView: WKWebView) {
        Task { @MainActor [weak browser] in
            if let t = browser?.tabs.first(where: { $0.web === webView }) { browser?.close(t.id) }
        }
    }
}

struct AppBrowserView: View {
    @ObservedObject var browser = AppBrowser.shared
    @AppStorage("browserSessionPanel") private var panel = false
    var isDocked = false

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            if let t = browser.tab { BrowserToolbar(tab: t, panel: $panel).id(t.id) }
            if let note = browser.note {
                Text(note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.bottom, 4)
            }
            BrowserStatusRows(web: browser.tab?.web)
            Divider()
            HStack(spacing: 0) {
                if let t = browser.tab {
                    BrowserWeb(view: t.web).id(t.id)
                } else {
                    Text(L("No tab open", "Kein Tab offen")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if panel { Divider(); BrowserSessionsPanel().frame(width: 330) }
            }
        }
        .frame(minWidth: isDocked ? 380 : 820, minHeight: isDocked ? 300 : 500)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(browser.tabs) { BrowserTabButton(tab: $0, selected: browser.current == $0.id) }
                    Button { browser.newTab() } label: { Image(systemName: "plus") }
                        .keyboardShortcut("t")
                        .help(L("New tab (⌘T)", "Neuer Tab (⌘T)")).accessibilityLabel(L("New tab", "Neuer Tab"))
                }
            }
            Button("Claude") { browser.show(AppBrowser.claude) }
            Button("Claude Code") { browser.show(AppBrowser.claudeCode) }
            Button { browser.show(AppBrowser.chatGPT) } label: { Text(verbatim: "ChatGPT") }
            HostBrowserLinks()
            if isDocked {
                Button { browser.open() } label: { Image(systemName: "macwindow") }
                    .help(L("Open in its own window", "In eigenem Fenster öffnen")).accessibilityLabel(L("Own window", "Eigenes Fenster"))
                Button { browser.docked = false } label: { Image(systemName: "xmark") }
                    .help(L("Hide the browser", "Browser ausblenden")).accessibilityLabel(L("Hide the browser", "Browser ausblenden"))
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 8).padding(.top, 6)
    }
}

struct BrowserTabButton: View {
    @ObservedObject var tab: BrowserTab
    let selected: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button { AppBrowser.shared.current = tab.id } label: { Text(Demo.mask(tab.label)).lineLimit(1).frame(maxWidth: 160) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            Button { AppBrowser.shared.close(tab.id) } label: { Image(systemName: "xmark").font(.caption2) }
                .buttonStyle(.plain).accessibilityLabel(L("Close tab", "Tab schließen"))
                .help(L("Close tab (⌘W in the browser window)", "Tab schließen (⌘W im Browser-Fenster)"))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct BrowserToolbar: View {
    @ObservedObject var tab: BrowserTab
    @Binding var panel: Bool
    @ObservedObject var browser = AppBrowser.shared
    @ObservedObject var cleaner = CloudCleaner.shared
    @State private var address = ""
    @FocusState private var typing: Bool
    @State private var showThreads = false
    @State private var logins: [SavedLogin] = []
    @State private var loginNote: String?
    @State private var addingLogin = false

    private func pickCSV() {
        guard let said = BrowserLogins.pickCSV() else { return }
        loginNote = said
        logins = BrowserLogins.store.list()
    }
    @State private var importNote: String?
    @ObservedObject private var chrome = ChromeSignIn.shared

    private func importCookies(_ p: ChromeProfile, _ t: ChromeCookieImport.Target, account: String?) async {
        let store: WKWebsiteDataStore?
        switch t {
        case .claude: store = account.flatMap { CloudCleaner.store($0) }
        case .chatgpt: store = AppBrowser.store
        case .console: store = tab.web.configuration.websiteDataStore   // the credit account of this tab, never the shared one
        }
        guard let store else { importNote = L("No Claude account selected.", "Kein Claude-Konto gewählt."); return }
        let r = await ChromeCookieImport.run(profile: p, target: t, into: store)
        importNote = r.error ?? L("\(r.imported) cookies taken over. Reload the page.", "\(r.imported) Cookies übernommen. Seite neu laden.")
        if r.error == nil { tab.web.reload() }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { tab.web.goBack() } label: { Image(systemName: "chevron.left") }.help(L("Back", "Zurück"))
                .accessibilityLabel(L("Back", "Zurück"))
            Button { tab.web.goForward() } label: { Image(systemName: "chevron.right") }.help(L("Forward", "Vor"))
                .accessibilityLabel(L("Forward", "Vor"))
            Button { tab.web.reload() } label: { Image(systemName: "arrow.clockwise") }.help(L("Reload (⌘R in the browser window)", "Neu laden (⌘R im Browser-Fenster)"))
                .accessibilityLabel(L("Reload", "Neu laden"))
            if tab.loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            TextField(L("Address or search", "Adresse oder Suche"), text: $address)
                .textFieldStyle(.roundedBorder).focused($typing)
                .onSubmit { typing = false; browser.go(address) }
                .help(L("Address or search (⌘L in the browser window)", "Adresse oder Suche (⌘L im Browser-Fenster)"))
                .onChange(of: browser.addressAsked) { _, _ in
                    typing = true
                    // The field has the focus one turn later; then its whole text is marked.
                    DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                }
            if cleaner.accounts.count > 1 {
                Picker(L("Claude account", "Claude-Konto"), selection: Binding(get: { browser.account ?? tab.account ?? cleaner.accounts.first(where: { cleaner.signedIn($0.id) })?.id ?? cleaner.accounts.first?.id ?? "" }, set: { browser.account = $0; browser.show(AppBrowser.claudeCode) })) {
                    ForEach(cleaner.accounts) { a in Text(Demo.mask(a.label)).tag(a.id) }
                }
                .labelsHidden().frame(maxWidth: 180)
            }
            ChromeSignInTools()
            ChromeAccountMapMenu()
            Menu {
                let here = logins.filter { BrowserCredentials.matches(page: tab.url, login: $0) }
                ForEach(here) { l in
                    Button(L("Fill in: ", "Ausfüllen: ") + Demo.mask(l.user) + " @ " + Demo.mask(l.host)) { Task { loginNote = await BrowserLogins.fill(l, in: tab.web) } }
                }
                if here.isEmpty { Text(L("No saved login for this page", "Keine gespeicherte Anmeldung für diese Seite")) }
                Divider()
                Button(L("Add …", "Hinzufügen …")) { addingLogin = true }
                Button(L("Import CSV …", "CSV importieren …")) { pickCSV() }
                if !logins.isEmpty {
                    Menu(L("Remove", "Entfernen")) {
                        ForEach(logins) { l in Button(Demo.mask(l.user) + " @ " + Demo.mask(l.host)) { if BrowserLogins.remove(l) { logins = BrowserLogins.store.list() } } }
                    }
                }
            } label: { Label(L("Logins", "Zugangsdaten"), systemImage: "key.fill") }
                .help(L("Sign-in details live in the macOS keychain; Touch ID asks before one is used. Filled in only on the exact saved site, never submitted.", "Zugangsdaten liegen im macOS-Schlüsselbund; Touch ID fragt vor jeder Nutzung. Nur auf genau der gespeicherten Seite ausgefüllt, nie abgeschickt."))
                .onAppear { logins = BrowserLogins.store.list() }
                .popover(isPresented: $addingLogin, arrowEdge: .bottom) {
                    LoginAddForm(host: BrowserCredentials.host(tab.url?.absoluteString ?? "") ?? "") { h, u, p in
                        loginNote = BrowserLogins.store.save(host: h, user: u, password: p) ?? L("Saved in the keychain.", "Im Schlüsselbund gespeichert.")
                        logins = BrowserLogins.store.list(); addingLogin = false
                    }
                }
                .alert(loginNote ?? "", isPresented: Binding(get: { loginNote != nil }, set: { if !$0 { loginNote = nil } })) {}
            Menu {
                let acct = browser.account ?? tab.account ?? cleaner.accounts.first(where: { cleaner.signedIn($0.id) })?.id ?? cleaner.accounts.first?.id
                if tab.storeKey.hasPrefix(AppBrowser.balanceKey), tab.web.url?.host == BillingPage.keys.host {
                    ForEach(chrome.chromeProfiles) { p in
                        Button(L("This page ← ", "Diese Seite ← ") + p.title) { Task { await importCookies(p, .console, account: nil) } }
                    }
                    Divider()
                }
                ForEach(chrome.chromeProfiles) { p in
                    Button(L("Claude ← ", "Claude ← ") + p.title) { Task { await importCookies(p, .claude, account: acct) } }
                    Button(L("ChatGPT ← ", "ChatGPT ← ") + p.title) { Task { await importCookies(p, .chatgpt, account: nil) } }
                }
            } label: { Label(L("Sign in from Chrome", "Aus Chrome anmelden"), systemImage: "person.badge.key") }
                .task { await chrome.loadProfiles() }
                .help(L("Copies your existing Chrome sign-in (cookies of that site only) into this browser. The keychain asks first.", "Übernimmt deine bestehende Chrome-Anmeldung (nur Cookies dieser Seite) in diesen Browser. Der Schlüsselbund fragt vorher."))
                .alert(importNote ?? "", isPresented: Binding(get: { importNote != nil }, set: { if !$0 { importNote = nil } })) {}
            Button(L("ChatGPT sessions …", "ChatGPT-Sitzungen …")) { showThreads = true; Task { await browser.loadThreads() } }
                .popover(isPresented: $showThreads, arrowEdge: .bottom) { ChatGPTThreadList { showThreads = false } }
            GitHubMenu(tab: tab)
            BrowserUsageMenu()
            BrowserSearchMenu()
            if AppBrowser.isChatGPT(tab.url) {
                Button(L("Hand to Claude", "An Claude übergeben")) { Task { await browser.handOverPage() } }
                    .buttonStyle(.borderedProminent)
                    .help(L("Saves the open conversation (or the selected text) as a .md brief and starts Claude Code with it", "Speichert das offene Gespräch (oder den markierten Text) als .md-Auftrag und startet damit Claude Code"))
            }
            HostBrowserLogButton(url: tab.url)
            Toggle(isOn: $panel) { Image(systemName: "sidebar.right") }.toggleStyle(.button)
                .help(L("Claude sessions", "Claude-Sitzungen")).accessibilityLabel(L("Claude sessions", "Claude-Sitzungen"))
        }
        .controlSize(.small)
        .padding(8)
        .onReceive(ChatGPTStatus.shared.$openList) { if $0 != nil { showThreads = true; Task { await browser.loadThreads() } } }
        .onAppear { address = tab.url?.absoluteString ?? "" }
        .onChange(of: tab.url) { _, u in if !typing { address = u?.absoluteString ?? "" } }
    }
}

/// Asks for host, user and password; the password goes straight to the keychain and is not kept here.
struct LoginAddForm: View {
    @State var host: String
    let save: (String, String, String) -> Void
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Save a login in the keychain", "Zugangsdaten im Schlüsselbund speichern")).font(.headline)
            TextField(L("Site (e.g. example.com)", "Seite (z. B. example.com)"), text: $host).textFieldStyle(.roundedBorder)
            TextField(L("User name or email", "Benutzername oder E-Mail"), text: $user).textFieldStyle(.roundedBorder)
            SecureField(L("Password", "Passwort"), text: $password).textFieldStyle(.roundedBorder)
            Button(L("Save", "Speichern")) {
                guard let h = BrowserCredentials.host(host) else { return }
                save(h, user, password); password = ""
            }
            .disabled(BrowserCredentials.host(host) == nil || user.isEmpty || password.isEmpty)
        }
        .padding(12).frame(width: 300)
    }
}

struct BrowserWeb: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> NSView { let c = NSView(); attach(c); return c }
    func updateNSView(_ c: NSView, context: Context) { if view.superview !== c { attach(c) } }
    private func attach(_ c: NSView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: c.leadingAnchor), view.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                                     view.topAnchor.constraint(equalTo: c.topAnchor), view.bottomAnchor.constraint(equalTo: c.bottomAnchor)])
    }
}
