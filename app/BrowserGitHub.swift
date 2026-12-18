// Deploy Center — GitHub in the browser, read only: a quick link to the open pull requests of the projects (the list
// comes from `deploys review-queue`, nothing guessed), and a click that reads title, state and size of the pull
// request page that is open into an overview. The browser never merges, closes or comments: no button here acts on a
// page, the script only reads. github.com tabs have a cookie store of their own; the person signs in themselves.

import SwiftUI
import WebKit

enum GitHubPR {
    /// owner/repo and number of a github.com pull request address, else nil. Pure.
    static func parse(_ url: URL?) -> (repo: String, number: Int)? {
        guard let url, let h = url.host?.lowercased(), WebPolicy.under(h, "github.com") else { return nil }
        let p = url.path.split(separator: "/").map(String.init)
        guard p.count >= 4, p[2] == "pull", let n = Int(p[3]), n > 0 else { return nil }
        return ("\(p[0])/\(p[1])", n)
    }

    static func isGitHub(_ url: URL?) -> Bool {
        guard let h = url?.host?.lowercased() else { return false }
        return WebPolicy.under(h, "github.com")
    }

    /// What the page script reports.
    struct Page: Decodable { let title: String?; let state: String?; let files: String?; let diff: String? }

    struct Summary: Identifiable, Equatable {
        let repo: String; let number: Int; let title: String; let state: String; let diff: String; let url: URL
        var id: String { "\(repo)#\(number)" }
    }

    /// Reads only: the page's own texts, no click, no form.
    static let readScript = """
    (() => {
      const q = s => (document.querySelector(s) || {}).innerText || '';
      return JSON.stringify({ title: q('.js-issue-title') || document.title, state: q('.State'),
        files: q('#files_tab_counter'), diff: q('.toc-diff-stats') || q('.diffstat') });
    })()
    """

    /// A pull request page has a state label; a login or error page at a PR-shaped address does not. Pure.
    static func looksRead(_ page: Page) -> Bool { !clip(page.state, 20).isEmpty }

    static func clip(_ s: String?, _ n: Int) -> String {
        let t = (s ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.count > n ? String(t.prefix(n - 1)) + "…" : t
    }

    /// The overview line of a read page. Pure.
    static func summary(_ page: Page, url: URL) -> Summary? {
        guard let id = parse(url) else { return nil }
        let size = [clip(page.files, 12).isEmpty ? "" : L("\(clip(page.files, 12)) files", "\(clip(page.files, 12)) Dateien"), clip(page.diff, 60)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return Summary(repo: id.repo, number: id.number, title: clip(page.title, 140), state: clip(page.state, 20), diff: size,
                       url: URL(string: "https://github.com/\(id.repo)/pull/\(id.number)") ?? url)
    }
}

/// One row of `deploys review-queue --all --json`.
struct GitHubQueueRow: Decodable, Identifiable, Equatable {
    let repo: String
    let number: String
    let title: String?
    let author: String?
    let draft: Bool?
    let url: String?
    var id: String { "\(repo)#\(number)" }
}

@MainActor final class GitHubPRStore: ObservableObject {
    static let shared = GitHubPRStore()
    @Published private(set) var queue: [GitHubQueueRow] = []
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    @Published private(set) var summaries: [GitHubPR.Summary] = []
    @Published var note: String?

    func load() async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        if let rows = try? await Tool.json(["review-queue", "--all", "--json"], as: [GitHubQueueRow].self, timeout: 90) {
            queue = rows; note = nil; loaded = true
        } else {
            note = L("The open pull requests could not be read.", "Die offenen Pull Requests ließen sich nicht lesen.")
        }
    }

    /// Reads the pull request page that is open in this tab, on a click.
    func read(_ tab: BrowserTab?) async {
        note = nil
        guard let web = tab?.web, let url = web.url, GitHubPR.parse(url) != nil else {
            note = L("Open a pull request page on github.com first.", "Zuerst eine Pull-Request-Seite auf github.com öffnen."); return
        }
        guard let json = try? await web.evaluateJavaScript(GitHubPR.readScript) as? String,
              let page = try? JSONDecoder().decode(GitHubPR.Page.self, from: Data(json.utf8)),
              web.url == url, GitHubPR.looksRead(page),   // still the same document, and a real pull request page
              let s = GitHubPR.summary(page, url: url) else {
            note = L("The page could not be read.", "Die Seite ließ sich nicht lesen."); return
        }
        summaries.removeAll { $0.id == s.id }
        summaries.insert(s, at: 0)
    }
}

extension AppBrowser {
    private static let githubStoreID = UUID(uuidString: "A3D2F6B1-52C4-4E8A-9B17-6E0C5D4F8A21")!

    /// The cookie store of a tab with no Claude account: github.com has its own, every other address the browser's.
    static func plainStore(for url: URL) -> WKWebsiteDataStore {
        switch storeKey(url) {
        case "github": return WKWebsiteDataStore(forIdentifier: githubStoreID)
        case "host": return WKWebsiteDataStore(forIdentifier: HostBrowser.storeID)
        default: return WKWebsiteDataStore(forIdentifier: storeID)
        }
    }

    /// Which plain store an address belongs to. Pure.
    static func storeKey(_ url: URL?) -> String {
        if GitHubPR.isGitHub(url) { return "github" }
        return HostBrowser.platform(url) != nil ? "host" : "plain"
    }
}

struct GitHubMenu: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var store = GitHubPRStore.shared
    @ObservedObject var browser = AppBrowser.shared
    @State private var open = false

    var body: some View {
        Button(L("Pull requests …", "Pull Requests …")) { open = true; Task { await store.load() } }
            .popover(isPresented: $open, arrowEdge: .bottom) { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Open pull requests of the projects", "Offene Pull Requests der Projekte")).font(.headline)
                Spacer()
                if store.loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Reload", "Neu laden")) { Task { await store.load() } }.disabled(store.loading)
            }
            if let n = store.note { Text(n).font(.caption).foregroundStyle(.secondary) }
            if store.queue.isEmpty && store.loaded && !store.loading {
                Text(L("No open pull request found.", "Keine offene Pull Request gefunden.")).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(store.queue) { r in
                        HStack {
                            Text(Demo.mask("\(r.repo)#\(r.number)")).font(.caption.monospaced())
                            Text(Demo.mask(r.title ?? "")).lineLimit(1)
                            if r.draft == true { Text(L("draft", "Entwurf")).font(.caption2).foregroundStyle(.secondary) }
                            Spacer()
                            Button(L("Open", "Öffnen")) { if let u = r.url.flatMap(URL.init(string:)) { browser.show(u) } }
                                .disabled(GitHubPR.parse(r.url.flatMap(URL.init(string:))) == nil)
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(max(store.queue.count, 1)) * 26, 220))
            Divider()
            HStack {
                Text(L("Overview of read pages", "Übersicht gelesener Seiten")).font(.subheadline.bold())
                Spacer()
                Button(L("Read this page", "Diese Seite lesen")) { Task { await store.read(tab) } }
                    .disabled(GitHubPR.parse(tab.url) == nil)
                    .help(L("Reads title, state and size of the open pull request page. Nothing is changed on GitHub.",
                            "Liest Titel, Status und Größe der offenen Pull-Request-Seite. Auf GitHub wird nichts geändert."))
            }
            ForEach(store.summaries) { s in
                VStack(alignment: .leading, spacing: 1) {
                    Text(Demo.mask("\(s.repo)#\(s.number) · \(s.title)")).lineLimit(1)
                    Text([s.state, s.diff].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: 560, alignment: .leading)
    }
}
