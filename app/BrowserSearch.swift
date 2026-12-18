// Deploy Center — one search over what the browser knows: the Claude Code sessions on this Mac, the ChatGPT sessions
// and the titles of the open pull requests. A click on a hit opens the matching tab or list. Reading only.

import SwiftUI

enum BrowserSearch {
    enum Kind { case claude, chatgpt, pullRequest }
    struct Hit: Identifiable, Equatable {
        let id: String
        let kind: Kind
        let title: String
        let detail: String
        let url: URL?
    }

    /// The hits for a query: every word must be in title or detail. Empty query: no hits. Pure.
    static func hits(_ query: String, claude: [Hit], chatgpt: [Hit], prs: [Hit]) -> [Hit] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return (claude + chatgpt + prs).filter { h in
            let hay = (h.title + " " + h.detail).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

struct BrowserSearchMenu: View {
    @ObservedObject var browser = AppBrowser.shared
    @ObservedObject var local = SessionControlStore.shared
    @ObservedObject var prs = GitHubPRStore.shared
    @AppStorage("browserSessionPanel") private var panel = false
    @State private var open = false
    @State private var query = ""

    private var hits: [BrowserSearch.Hit] {
        let claude = local.live.map { BrowserSearch.Hit(id: "c:" + $0.session, kind: .claude, title: $0.folder, detail: $0.state, url: nil) }
        let chat = browser.threads.map { BrowserSearch.Hit(id: "g:" + $0.id, kind: .chatgpt, title: CodexThreads.shortTitle($0.title),
                                                           detail: ($0.cwd ?? "").split(separator: "/").last.map(String.init) ?? "", url: nil) }
        let pr = prs.queue.map { BrowserSearch.Hit(id: "p:" + $0.id, kind: .pullRequest, title: $0.title ?? "", detail: $0.id,
                                                    url: $0.url.flatMap(URL.init(string:))) }
        return BrowserSearch.hits(query, claude: claude, chatgpt: chat, prs: pr)
    }

    var body: some View {
        Button(L("Search all …", "Alles durchsuchen …")) {
            open = true
            Task {
                await local.refresh()
                if !browser.threadsLoaded { await browser.loadThreads() }
                if !prs.loaded || prs.note != nil { await prs.load() }
            }
        }
        .popover(isPresented: $open, arrowEdge: .bottom) { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L("Claude sessions, ChatGPT sessions, pull requests", "Claude-Sitzungen, ChatGPT-Sitzungen, Pull Requests"), text: $query)
                .textFieldStyle(.roundedBorder)
            if let n = prs.note { Text(n).font(.caption).foregroundStyle(.orange) }
            if local.live.isEmpty {
                Text(L("No running Claude Code session is listed (the Claude Code line may be off).", "Keine laufende Claude-Code-Sitzung gelistet (die Claude-Code-Zeile ist evtl. aus)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty && hits.isEmpty {
                Text(L("Nothing found.", "Nichts gefunden.")).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(hits) { h in
                        Button { go(h) } label: {
                            HStack {
                                Text(label(h.kind)).font(.caption2).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                                Text(Demo.mask(h.title)).lineLimit(1)
                                Spacer()
                                Text(Demo.mask(h.detail)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 240)
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: 520, alignment: .leading)
    }

    private func label(_ k: BrowserSearch.Kind) -> String {
        switch k {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .pullRequest: return "PR"
        }
    }

    private func go(_ h: BrowserSearch.Hit) {
        open = false
        switch h.kind {
        case .claude: panel = true
        case .chatgpt:
            browser.show(AppBrowser.chatGPT)
            ChatGPTStatus.shared.openList = query
        case .pullRequest: if let u = h.url { browser.show(u) }
        }
    }
}
