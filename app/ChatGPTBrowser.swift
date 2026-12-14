// Deploy Center — ChatGPT in its own window: chatgpt.com with a cookie store of its own, and a button that hands the
// open conversation to a new Claude Code session (ChatGPTHandover.swift). The person signs in there themselves; Deploy
// Center never sees, stores or types a password, key or token, and calls no ChatGPT interface: it reads the text on the
// page, and only when the button is clicked. A "verify you are human" page is left to the person.

import SwiftUI
import AppKit
import WebKit

@MainActor final class ChatGPTBrowser: ObservableObject {
    static let shared = ChatGPTBrowser()
    static let home = URL(string: "https://chatgpt.com/")!
    /// The cookie store of this window only, so the sign-in stays after a restart.
    private static let storeID = UUID(uuidString: "6F1C2C3E-9A57-4D0B-8E2D-C4A7B1D90F52")!

    @Published var note: String?
    @Published var threads: [CodexThreads.Entry] = []
    @Published var threadsLoaded = false
    private var window: NSWindow?
    private let nav = ChatGPTNav()

    private(set) lazy var web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.storeID)
        // Without a browser name in the user agent chatgpt.com can answer "unsupported browser".
        c.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = nav; v.uiDelegate = nav
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: Self.home))
        return v
    }()

    func open() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 820), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "ChatGPT"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: ChatGPTView())
            if !w.setFrameUsingName("ChatGPT") { w.center() }
            w.setFrameAutosaveName("ChatGPT")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func reload() { web.reload() }
    func goHome() { web.load(URLRequest(url: Self.home)) }

    /// The ChatGPT desktop app, when it is installed (Google sign-in often refuses embedded windows).
    var desktopApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.chat") }
    func openDesktopApp() {
        if let u = desktopApp { NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration()) }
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
        // A stray double click must not replace the conversation: only a real passage counts.
        if selected.count >= 40 { return [ChatGPTMessage(role: "assistant", text: selected)] }
        return ChatGPTHandover.cleaned((page.messages ?? []).map { ChatGPTMessage(role: $0.role ?? "?", text: $0.text ?? "") })
    }

    func handOverPage() async {
        note = nil
        guard let host = web.url?.host?.lowercased(), host == "chatgpt.com" || host.hasSuffix(".chatgpt.com") else {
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
        deliver(title: title, source: page.url ?? "https://chatgpt.com/", folder: nil, messages: messages)
    }

    func loadThreads() async {
        threads = await CodexThreads.list()
        threadsLoaded = true
    }

    func handOver(_ t: CodexThreads.Entry) async {
        note = nil
        let messages = await CodexThreads.messages(t.id)
        guard !messages.isEmpty else {
            note = L("This session has no readable messages.", "Diese Sitzung hat keine lesbaren Nachrichten."); return
        }
        deliver(title: CodexThreads.shortTitle(t.title), source: L("Local session from ~/.codex", "Lokale Sitzung aus ~/.codex"),
                folder: t.cwd, messages: messages)
    }

    private func deliver(title: String, source: String, folder: String?, messages: [ChatGPTMessage]) {
        do {
            let prompt = try ChatGPTHandover.prepare(title: title, source: source, folder: folder, messages: messages)
            ClaudeOpen.open(prompt: prompt)
            note = L("\(messages.count) message(s) handed over: send the prompt in Claude.", "\(messages.count) Nachricht(en) übergeben: in Claude noch den Prompt absenden.")
        } catch {
            note = L("Could not write the file: ", "Die Datei ließ sich nicht schreiben: ") + error.localizedDescription
        }
    }
}

/// Keeps the window on ChatGPT and its sign-in pages; anything else opens in the default browser.
final class ChatGPTNav: NSObject, WKNavigationDelegate, WKUIDelegate {
    static func allowed(_ u: URL?) -> Bool {
        guard let u, let h = u.host?.lowercased() else { return true }
        let domains = ["chatgpt.com", "openai.com", "cloudflare.com"]
        let exact = ["accounts.google.com", "appleid.apple.com", "login.microsoftonline.com", "login.live.com"]
        return exact.contains(h) || domains.contains { h == $0 || h.hasSuffix("." + $0) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame ?? true else { return .allow }
        if Self.allowed(action.request.url) { return .allow }
        if let u = action.request.url, ["http", "https"].contains(u.scheme ?? "") { await MainActor.run { _ = NSWorkspace.shared.open(u) } }
        return .cancel
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url {
            if Self.allowed(u) { webView.load(URLRequest(url: u)) } else { NSWorkspace.shared.open(u) }
        }
        return nil
    }
}

struct ChatGPTView: View {
    @ObservedObject var browser = ChatGPTBrowser.shared
    @State private var showThreads = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { browser.web.goBack() } label: { Image(systemName: "chevron.left") }.help(L("Back", "Zurück"))
                    .accessibilityLabel(L("Back", "Zurück"))
                Button { browser.web.goForward() } label: { Image(systemName: "chevron.right") }.help(L("Forward", "Vor"))
                    .accessibilityLabel(L("Forward", "Vor"))
                Button { browser.reload() } label: { Image(systemName: "arrow.clockwise") }.help(L("Reload", "Neu laden"))
                    .accessibilityLabel(L("Reload", "Neu laden"))
                Button { browser.goHome() } label: { Image(systemName: "house") }.help(L("New chat", "Neuer Chat"))
                    .accessibilityLabel(L("New chat", "Neuer Chat"))
                if browser.desktopApp != nil {
                    Button(L("Open ChatGPT app", "ChatGPT-App öffnen")) { browser.openDesktopApp() }
                        .help(L("If signing in does not work in this window", "Falls die Anmeldung in diesem Fenster nicht klappt"))
                }
                Spacer()
                if let note = browser.note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                }
                Button(L("Local sessions …", "Lokale Sitzungen …")) { showThreads = true; Task { await browser.loadThreads() } }
                    .popover(isPresented: $showThreads, arrowEdge: .bottom) { ChatGPTThreadList { showThreads = false } }
                Button(L("Continue in Claude", "In Claude weiterarbeiten")) { Task { await browser.handOverPage() } }
                    .buttonStyle(.borderedProminent)
                    .help(L("Hands the open conversation (or the selected text) to a new Claude Code session", "Übergibt das offene Gespräch (oder den markierten Text) an eine neue Claude-Code-Sitzung"))
            }
            .controlSize(.small)
            .padding(8)
            Divider()
            ChatGPTWeb(view: browser.web)
        }
        .frame(minWidth: 720, minHeight: 480)
    }
}

/// The threads under ~/.codex, each with a button that hands it over.
struct ChatGPTThreadList: View {
    let close: () -> Void
    @ObservedObject var browser = ChatGPTBrowser.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Sessions of the ChatGPT app and Codex on this Mac", "Sitzungen der ChatGPT-App und von Codex auf diesem Mac")).font(.headline)
            if browser.threads.isEmpty {
                Text(browser.threadsLoaded ? L("None found under ~/.codex.", "Unter ~/.codex keine gefunden.") : L("Loading …", "Lädt …"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(browser.threads) { t in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(Demo.mask(CodexThreads.shortTitle(t.title))).lineLimit(1)
                                    Text(detail(t)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Button(L("Continue in Claude", "In Claude weiterarbeiten")) { close(); Task { await browser.handOver(t) } }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(12)
        .frame(width: 520, alignment: .leading)
    }

    private func detail(_ t: CodexThreads.Entry) -> String {
        let when = t.updated.map { uiDate(Date(timeIntervalSince1970: TimeInterval($0)), date: .abbreviated, time: .shortened) } ?? ""
        let folder = Demo.mask((t.cwd ?? "").split(separator: "/").last.map(String.init) ?? "")
        return [when, folder].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ChatGPTWeb: NSViewRepresentable {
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
