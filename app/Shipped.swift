// Deploy Center — Which pull requests go live: the ones waiting for the next deploy (the script's
// `pendingList`), the ones a deploy took out (journal lines with `prs`, written by `deploy` and
// `deploy-changed`, and by this app when a deploy it followed went live), and the header line
// "today N PRs merged · M live" (`deploys merges --days 1 --json`).

import SwiftUI

/// One pull request by number and title, as the script writes it ({"n": 12, "title": "…"}).
/// Tolerant: a title that is missing or not text is empty, never a lost journal line.
struct ShippedPR: Codable, Hashable, Identifiable {
    let n: Int
    let title: String
    var id: Int { n }
    init(n: Int, title: String) { self.n = n; self.title = title }
    private enum K: String, CodingKey { case n, title }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        n = (try? c.decode(Int.self, forKey: .n)) ?? (try? c.decode(Double.self, forKey: .n)).flatMap { Int(exactly: $0) } ?? 0
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
    }
}

extension JournalEntry {
    /// The same entry with the pull requests it took live (nil or empty: none known).
    func with(prs list: [ShippedPR]?, repo r: String?) -> JournalEntry {
        var e = self
        if let list, !list.isEmpty { e.prs = list; e.repo = r }
        return e
    }
}

/// `deploys merges --json`, the parts the header reads.
struct MergesReply: Decodable {
    struct Day: Decodable { let date: String; let total: Int?; let live: Int?; let complete: Bool? }
    let today: Day?
    let rateLimited: Bool?
}

enum Shipped {
    /// "Today: 1 PR merged · 0 live", the header line.
    static func headline(merged: Int, live: Int) -> String {
        L("Today: \(plural(merged, "PR", "PRs")) merged · \(live) live", "Heute: \(plural(merged, "PR", "PRs")) gemergt · \(live) live")
    }

    /// The journal entries of one project that list pull requests, newest first: what each deploy took live.
    static func entries(_ item: Item, in list: [JournalEntry], limit: Int = 5) -> [JournalEntry] {
        Array(list.reversed().filter { e in
            e.name == item.name && e.platform.lowercased() == item.platform.cli.lowercased()
                && !(e.prs ?? []).isEmpty && !["failed", "cancelled", "skipped", "rollback"].contains(e.result)
        }.prefix(limit))
    }

    /// The pull request's (or GitLab merge request's) page; nil without a plain "owner/name" or "host/group/name".
    static func prURL(repo: String?, n: Int) -> URL? {
        guard let r = repo, n > 0, r.split(separator: "/").count >= 2, r.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) }) else { return nil }
        // Three parts without a dot in front are not a GitLab host.
        if case .gitlab(let host) = GitHost(repo: r), !host.contains(".") { return nil }
        return GitHost.prURL(r, n)
    }

    /// What VoiceOver says for the link: GitLab calls it a merge request.
    static func openLabel(repo: String?, n: Int) -> String {
        GitHost(repo: repo) == .github ? L("Open pull request \(n) on GitHub", "Pull Request \(n) auf GitHub öffnen")
                                       : L("Open merge request \(n) on GitLab", "Merge Request \(n) auf GitLab öffnen")
    }

    /// Whether the deploy of an entry is known to be live: the app saw it go live, or the project
    /// now serves the commit the start built (the CLI only starts; it does not wait).
    static func isLive(_ e: JournalEntry, item: Item?) -> Bool {
        if e.result == "live" || e.result == "forced" { return true }
        guard let s = e.sha, !s.isEmpty, let live = item?.lastSha, !live.isEmpty else { return false }
        return live.hasPrefix(s) || s.hasPrefix(live)
    }

    /// The pull requests that went live today (the local day, as `deploys merges` counts it), each once per repo.
    static func liveToday(_ list: [JournalEntry], items: [Item], now: Date = Date(), cal: Calendar = .current) -> Int {
        var seen = Set<String>()
        for e in list where cal.isDate(e.at, inSameDayAs: now) {
            guard let prs = e.prs, !prs.isEmpty else { continue }
            let item = items.first { $0.name == e.name && $0.platform.cli.lowercased() == e.platform.lowercased() }
            guard isLive(e, item: item) else { continue }
            for p in prs { seen.insert("\(e.repo ?? e.name)#\(p.n)") }
        }
        return seen.count
    }
}

/// In a project's detail: "Goes live with the next deploy" (waiting) and "Live with deploy …" (the last deploys), folded.
struct ShippedSection: View {
    let item: Item
    /// Observer mode: the comment button is not offered.
    var observer = false
    @State private var commentPreview: String?
    @State private var commentBusy = false
    @State private var commentMessage: String?
    @State private var commentFailed = false
    @AppStorage("shippedOpen") private var open = false
    @State private var entries: [JournalEntry] = []
    /// The load in flight: a newer one cancels it, so an older answer (another project) never lands last.
    @State private var loading: Task<Void, Never>?
    /// Which load is the newest: an older answer that slips past the cancel is dropped.
    @State private var generation = 0

    var body: some View {
        let waiting = item.pendingList ?? []
        // The stack is there even while empty: a task on an EmptyView never runs, and the history would never load.
        VStack(alignment: .leading, spacing: 0) {
            if !waiting.isEmpty || !entries.isEmpty {
                DisclosureGroup(isExpanded: $open) {
                    // Bounded: a long list made the sheet taller than the screen, its header with "Close" out of reach.
                    ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if !waiting.isEmpty {
                            Text(L("These PRs go live with the next deploy", "Diese PRs gehen beim nächsten Deploy live"))
                                .font(.caption.weight(.semibold))
                            prList(waiting, repo: item.repo, more: (item.pendingPRs ?? waiting.count) - waiting.count)
                        }
                        ForEach(entries, id: \.id) { e in
                            let live = Shipped.isLive(e, item: item)
                            Text(live ? L("Live with deploy \(label(e)) · \(uiTime(e.at))", "Mit Deploy \(label(e)) live gegangen · \(uiTime(e.at))")
                                      : L("Started with deploy \(label(e)) · \(uiTime(e.at)), not live yet", "Mit Deploy \(label(e)) gestartet · \(uiTime(e.at)), noch nicht live"))
                                .font(.caption.weight(.semibold)).foregroundStyle(live ? Color.primary : Color.secondary)
                            prList(e.prs ?? [], repo: e.repo, more: 0)
                        }
                        commentControls
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    }
                    .frame(height: listHeight)
                } label: {
                    Text(waiting.isEmpty ? L("Pull requests that went live", "Live gegangene Pull Requests")
                                         : L("Pull requests: \(item.pendingPRs ?? waiting.count) waiting", "Pull Requests: \(item.pendingPRs ?? waiting.count) wartend"))
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .task(id: item.id) { load() }
        .onDisappear { loading?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in load() }
    }

    /// Roughly one line per PR and heading, at most 220 points; beyond that the list scrolls.
    private var listHeight: CGFloat {
        let waiting = min(item.pendingList?.count ?? 0, 30)
        let lines = entries.reduce(waiting + 1) { $0 + min($1.prs?.count ?? 0, 30) + 1 }
        return min(CGFloat(lines) * 22 + (commentable ? 30 : 0), 220)
    }

    /// "Live" comments only for a deploy the journal says went live; the newest deploy is the one `comment-live` reads.
    private var commentable: Bool {
        guard !observer, !Demo.on, let e = entries.first else { return false }
        return e.result == "live" || e.result == "forced"
    }

    @ViewBuilder private var commentControls: some View {
        if commentable {
            HStack(spacing: 8) {
                Button(L("Comment \"live\" on these PRs …", "„Ist live“ an diese PRs schreiben …")) { previewComment() }
                    .disabled(commentBusy)
                    .help(L("Shows the list and the text first; nothing is written before you confirm.",
                            "Zeigt erst Liste und Text; ohne deine Bestätigung wird nichts geschrieben."))
                if commentBusy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            .confirmationDialog(L("Comment on these pull requests?", "An diese Pull Requests kommentieren?"),
                                isPresented: Binding(get: { commentPreview != nil }, set: { if !$0 { commentPreview = nil } }),
                                titleVisibility: .visible) {
                Button(L("Write comments", "Kommentare schreiben")) { writeComments() }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { Text(commentPreview ?? "") }
        }
        if let m = commentMessage {
            if commentFailed { ErrorText(m) } else { Text(m).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func previewComment() {
        commentBusy = true; commentMessage = nil
        let name = item.name
        Task {
            defer { commentBusy = false }
            do {
                // Without --yes the script only says what it would do.
                let out = String(decoding: try await Tool.run(["comment-live", name], timeout: 60), as: UTF8.self)
                let text = LogTools.maskSecrets(out).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix("Would comment") { commentPreview = text } else { commentMessage = text; commentFailed = false }
            } catch { commentMessage = LogTools.maskSecrets(error.localizedDescription); commentFailed = true }
        }
    }

    private func writeComments() {
        commentBusy = true
        let name = item.name
        Task {
            defer { commentBusy = false }
            guard await OwnerCheck.confirm(L("comment on pull requests", "an Pull Requests kommentieren")) else { return }
            do {
                let out = String(decoding: try await Tool.run(["comment-live", name, "--yes"], timeout: 120), as: UTF8.self)
                commentMessage = LogTools.maskSecrets(out).trimmingCharacters(in: .whitespacesAndNewlines); commentFailed = false
            } catch { commentMessage = LogTools.maskSecrets(error.localizedDescription); commentFailed = true }
        }
    }

    private func load() {
        let it = item
        loading?.cancel()
        generation += 1
        let g = generation
        loading = Task.detached(priority: .utility) {
            let list = Shipped.entries(it, in: Journal.load(limit: .max))
            guard !Task.isCancelled else { return }
            await MainActor.run { if g == generation { entries = list } }
        }
    }

    private func label(_ e: JournalEntry) -> String {
        if let d = e.deployId, !d.isEmpty { return String(d.prefix(12)) }
        return e.sha.map { String($0.prefix(7)) } ?? "?"
    }

    @ViewBuilder private func prList(_ prs: [ShippedPR], repo: String?, more: Int) -> some View {
        ForEach(prs.prefix(30)) { p in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !Demo.on, let url = Shipped.prURL(repo: repo, n: p.n) {
                    Link(GitHost.prLabel(repo, p.n), destination: url).font(.caption.monospacedDigit())
                        .accessibilityLabel(Shipped.openLabel(repo: repo, n: p.n))
                } else {
                    Text(GitHost.prLabel(repo, p.n)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(Demo.on ? L("Pull request", "Pull Request") : p.title).font(.caption).lineLimit(1).textSelection(.enabled)
            }
        }
        let rest = max(0, prs.count - 30) + max(0, more)
        if rest > 0 { Text(L("… and \(rest) more", "… und \(rest) weitere")).font(.caption).foregroundStyle(.secondary) }
    }
}

/// The header line "today N PRs merged · M live". Asked every 15 minutes; the script caches the count.
struct MergesHeadline: View {
    @ObservedObject var store: Store
    /// A click on the difference between merged and live: the projects that still wait.
    var showWaiting: () -> Void = {}
    @State private var merged: Int?
    @State private var live = 0

    var body: some View {
        // Not a Group: empty until the first answer, its task would never run and the line would never show.
        VStack(spacing: 0) {
            if let merged {
                Button(action: showWaiting) {
                Text(Shipped.headline(merged: merged, live: live))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    // The figures again: the line is cut off in a narrow window.
                    .help(Shipped.headline(merged: merged, live: live) + "\n"
                          + L("Merged: GitHub's search over the owners of your projects (your local day). Live: pull requests in a deploy that is live.",
                              "Gemergt: GitHub-Suche über die Owner deiner Projekte (dein Ortstag). Live: Pull Requests in einem Deploy, der live ist."))
                }
                .buttonStyle(.plain).disabled(merged <= live)
                .accessibilityHint(L("Shows the projects with changes that are not live", "Zeigt die Projekte mit Änderungen, die noch nicht live sind"))
            }
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in Task { await countLive() } }
        // The lists arrive after this line at launch, and a started deploy turns live with a later load.
        .onReceive(store.$items.debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in Task { await countLive() } }
    }

    private func refresh() async {
        if let r = try? await Tool.json(["merges", "--days", "1", "--json"], as: MergesReply.self, timeout: 300), let t = r.today?.total { merged = t }
        await countLive()
    }

    private func countLive() async {
        let items = store.allItems
        let n = await Task.detached(priority: .utility) { Shipped.liveToday(Journal.load(limit: 500), items: items) }.value
        live = n
    }
}
