// Deploy Center — Under the deploy question: the open Vercel preview comments of the waiting pull requests
// (`deploys comments <p> --repo o/r --prs …`). Comments hang on the branch of a pull request, not on the production
// branch. A hint only: nothing is held back. What the threads say is other people's text, shown as plain text.

import SwiftUI

/// `deploys comments <project> --repo <r> --prs <n,…> --json`. `open` is nil when the count could not be read.
struct PreviewComments: Decodable {
    struct PR: Decodable, Identifiable {
        let n: Int
        let open: Int?
        let more: Bool?
        let text: String?
        var id: Int { n }
    }
    let prs: [PR]
    let skipped: Int?

    var withOpen: [PR] { prs.filter { ($0.open ?? 0) > 0 } }
    /// Not read or not checked: said, so no count never looks like "nothing open".
    var unread: Int { prs.filter { $0.open == nil }.count + (skipped ?? 0) }

    /// The arguments for one project, nil where there is nothing to ask (no Vercel, no GitHub repo, nothing waiting).
    static func args(name: String, vercel: Bool, repo: String?, prs: [Int]) -> [String]? {
        guard vercel, let repo, GitHost(repo: repo) == .github, Store.safeArg(name) else { return nil }
        let parts = repo.split(separator: "/")
        let numbers = prs.filter { $0 > 0 }
        guard parts.count >= 2, !numbers.isEmpty else { return nil }
        return ["comments", name, "--repo", parts.suffix(2).joined(separator: "/"),
                "--prs", numbers.map(String.init).joined(separator: ","), "--json"]
    }

    static func openText(_ name: String, _ label: String, open: Int, more: Bool) -> String {
        let n = "\(open)" + (more ? "+" : "")
        return open == 1 && !more ? L("\(name) \(label): 1 open preview comment", "\(name) \(label): 1 offener Vorschau-Kommentar")
            : L("\(name) \(label): \(n) open preview comments", "\(name) \(label): \(n) offene Vorschau-Kommentare")
    }

    static func unreadText(_ name: String, _ count: Int) -> String {
        count == 1 ? L("\(name): preview comments of 1 pull request not read", "\(name): Vorschau-Kommentare von 1 Pull Request nicht gelesen")
            : L("\(name): preview comments of \(count) pull requests not read", "\(name): Vorschau-Kommentare von \(count) Pull Requests nicht gelesen")
    }
}

struct PreviewCommentsNote: View {
    let items: [Item]
    /// nil inside: the call failed.
    @State private var read: [String: PreviewComments?] = [:]
    @State private var reading = false
    @State private var shown: String?

    private func args(_ i: Item) -> [String]? {
        PreviewComments.args(name: i.name, vercel: i.platform == .vercel, repo: i.repo, prs: (i.pendingList ?? []).map(\.n))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if reading {
                Text(L("Reading preview comments …", "Vorschau-Kommentare werden gelesen …")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(items, id: \.id) { i in
                if let answer = read[Store.key(i)] { rows(i, answer) }
            }
        }
        .task(id: items.compactMap(args).map { $0.joined(separator: " ") }) {
            reading = items.contains { args($0) != nil && read[Store.key($0)] == nil }
            defer { reading = false }
            for i in items where read[Store.key(i)] == nil {
                guard let a = args(i) else { continue }
                let answer = try? await Tool.json(a, as: PreviewComments.self, timeout: 120)
                if Task.isCancelled { return }
                read[Store.key(i)] = .some(answer)
            }
        }
    }

    @ViewBuilder private func rows(_ i: Item, _ answer: PreviewComments?) -> some View {
        let name = Demo.mask(i.name)
        if let answer {
            ForEach(answer.withOpen) { p in
                let id = Store.key(i) + "#\(p.n)"
                HStack(spacing: 6) {
                    Label(PreviewComments.openText(name, GitHost.prLabel(i.repo, p.n), open: p.open ?? 0, more: p.more ?? false), systemImage: "text.bubble")
                        .font(.callout).foregroundStyle(.orange)
                    // In demo mode the comments stay closed: they can name anything.
                    if !Demo.on, let text = p.text, !text.isEmpty {
                        Button(L("View", "Ansehen")) { shown = id }
                            .buttonStyle(.link).font(.caption)
                            .popover(isPresented: Binding(get: { shown == id }, set: { if !$0 { shown = nil } })) {
                                ScrollView {
                                    Text(verbatim: text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                }
                                .frame(width: 520, height: 260)
                            }
                    }
                }
            }
            if answer.unread > 0 {
                Text(PreviewComments.unreadText(name, answer.unread)).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(L("\(name): preview comments not read", "\(name): Vorschau-Kommentare nicht gelesen")).font(.caption).foregroundStyle(.secondary)
        }
    }
}
