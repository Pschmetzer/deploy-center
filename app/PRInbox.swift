// Deploy Center — the review inbox: the open pull requests that need you (your review is asked, changes were requested,
// someone wrote since you last looked, conflicts), each with its link. `deploys prs` only searches your own pull
// requests and carries no comments, so this asks gh itself: when the window opens and on Reload, never on a timer.

import SwiftUI

struct PRInboxItem: Equatable, Identifiable {
    enum Reason: Equatable { case review, changes, comments(Int), conflicts }
    let repo: String
    let number: Int
    let title: String
    let author: String
    let url: URL
    var reasons: [Reason]
    var id: String { url.absoluteString }
}

struct PRInboxReport: Equatable {
    var items: [PRInboxItem]
    /// GitHub found more than one page of 50 holds.
    var cut = false

    static let query: String = {
        let fields = """
        issueCount nodes{... on PullRequest{number title url mergeable reviewDecision repository{nameWithOwner} author{login}
         comments(last:20){nodes{createdAt author{__typename login}}}
         reviews(last:20){nodes{createdAt:submittedAt author{__typename login}}}
         reviewThreads(last:30){nodes{comments(last:10){nodes{createdAt author{__typename login}}}}}}}
        """
        return "query{viewer{login} "
            + "asked: search(type:ISSUE,first:50,query:\"is:pr is:open archived:false review-requested:@me sort:updated-desc\"){\(fields)} "
            + "involved: search(type:ISSUE,first:50,query:\"is:pr is:open archived:false involves:@me sort:updated-desc\"){\(fields)}}"
    }()

    private struct Answer: Decodable {
        struct Author: Decodable { let __typename: String?; let login: String? }
        struct Note: Decodable { let createdAt: String?; let author: Author? }
        struct Notes: Decodable { let nodes: [Note] }
        struct Thread: Decodable { let comments: Notes }
        struct Threads: Decodable { let nodes: [Thread] }
        struct Node: Decodable {
            struct Repo: Decodable { let nameWithOwner: String }
            let number: Int?; let title: String?; let url: String?; let mergeable: String?; let reviewDecision: String?
            let repository: Repo?; let author: Author?; let comments: Notes?; let reviews: Notes?; let reviewThreads: Threads?
        }
        struct Search: Decodable { let issueCount: Int; let nodes: [Node] }
        struct Payload: Decodable {
            struct Viewer: Decodable { let login: String }
            let viewer: Viewer; let asked: Search; let involved: Search
        }
        let data: Payload
    }

    /// gh's answer as the list; nil when it is not one. `since` is when a pull request was last looked at: what others
    /// (not you, not a bot) wrote after it is new. Pull requests with no reason to look are left out. Pure.
    static func parse(_ data: Data, since: (String) -> Date) -> PRInboxReport? {
        guard let p = try? JSONDecoder().decode(Answer.self, from: data).data else { return nil }
        let me = p.viewer.login
        let iso = ISO8601DateFormatter()
        var seen = Set<String>()
        var items: [(PRInboxItem, Date)] = []
        for (node, asked) in p.asked.nodes.map({ ($0, true) }) + p.involved.nodes.map({ ($0, false) }) {
            guard let number = node.number, let link = node.url, let url = URL(string: link), url.scheme == "https",
                  let repo = node.repository?.nameWithOwner, seen.insert(link).inserted else { continue }
            let notes = (node.comments?.nodes ?? []) + (node.reviews?.nodes ?? [])
                + (node.reviewThreads?.nodes.flatMap(\.comments.nodes) ?? [])
            let after = since(link)
            let new = notes.compactMap { n -> Date? in
                guard n.author?.login != me, n.author?.__typename != "Bot",
                      let at = n.createdAt.flatMap(iso.date(from:)), at > after else { return nil }
                return at
            }
            let mine = node.author?.login == me
            var reasons: [PRInboxItem.Reason] = []
            if asked { reasons.append(.review) }
            if mine && node.reviewDecision == "CHANGES_REQUESTED" { reasons.append(.changes) }
            if !new.isEmpty { reasons.append(.comments(new.count)) }
            if mine && node.mergeable == "CONFLICTING" { reasons.append(.conflicts) }
            if reasons.isEmpty { continue }
            items.append((PRInboxItem(repo: repo, number: number, title: node.title ?? "", author: node.author?.login ?? "",
                                      url: url, reasons: reasons), new.max() ?? .distantPast))
        }
        // Asked reviews and requested changes first, then the newest writing.
        let rank = { (i: PRInboxItem) in i.reasons.contains(.review) ? 0 : i.reasons.contains(.changes) ? 1 : 2 }
        return PRInboxReport(items: items.sorted { (rank($0.0), $1.1) < (rank($1.0), $0.1) }.map(\.0),
                             cut: p.asked.issueCount > 50 || p.involved.issueCount > 50)
    }

    /// Adds what `deploys prs` knows about your own pull requests: it lists all of them, so one that has sat in conflict
    /// too long for the search's first page still shows. Pure.
    static func merged(_ items: [PRInboxItem], _ rows: [PRsReport.Row]) -> [PRInboxItem] {
        var out = items
        for row in rows {
            let reason: PRInboxItem.Reason
            switch row.state {
            case "changes": reason = .changes
            case "conflict": reason = .conflicts
            default: continue
            }
            guard let link = row.url, let url = URL(string: link), url.scheme == "https" else { continue }
            if let n = out.firstIndex(where: { $0.id == link }) {
                if !out[n].reasons.contains(reason) { out[n].reasons.append(reason) }
            } else {
                out.append(PRInboxItem(repo: row.repo, number: row.pr, title: row.title ?? "", author: "", url: url, reasons: [reason]))
            }
        }
        return out
    }

    static func text(_ r: PRInboxItem.Reason) -> String {
        switch r {
        case .review: return L("your review is asked", "dein Review ist angefragt")
        case .changes: return L("changes requested", "Änderungen angefordert")
        case .comments(let n): return n == 1 ? L("1 new comment", "1 neuer Kommentar") : L("\(n) new comments", "\(n) neue Kommentare")
        case .conflicts: return L("has conflicts", "hat Konflikte")
        }
    }
}

/// When you last looked, per pull request; before the first look at one, when the inbox was first opened.
enum PRInboxSeen {
    static func since(_ link: String, defaults d: UserDefaults = .standard) -> Date {
        let at = (d.dictionary(forKey: "prInboxSeen") as? [String: Double])?[link]
        if d.object(forKey: "prInboxSince") == nil { d.set(Date().timeIntervalSince1970, forKey: "prInboxSince") }
        return Date(timeIntervalSince1970: at ?? d.double(forKey: "prInboxSince"))
    }

    static func mark(_ link: String, at: Date, defaults d: UserDefaults = .standard) {
        var all = d.dictionary(forKey: "prInboxSeen") as? [String: Double] ?? [:]
        all[link] = at.timeIntervalSince1970
        d.set(all, forKey: "prInboxSeen")
    }
}

struct PRInboxView: View {
    @ObservedObject private var prs = PRsWatch.shared
    @State private var report: PRInboxReport?
    @State private var readAt = Date()
    @State private var loading = false
    @State private var failed = false
    @State private var forward: PRInboxItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Pull requests that need you", "Pull Requests, die dich brauchen")).font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button(L("Reload", "Neu laden")) { Task { await load() } }.disabled(loading)
            }
            if failed {
                Text(L("GitHub could not be asked. Is the GitHub CLI (gh) installed and signed in?",
                       "GitHub ließ sich nicht fragen. Ist die GitHub-CLI (gh) installiert und angemeldet?"))
                    .foregroundStyle(.red)
            }
            if let r = report {
                let items = PRInboxReport.merged(r.items, prs.report?.prs ?? [])
                if items.isEmpty {
                    Text(L("Nothing waits for you.", "Nichts wartet auf dich.")).foregroundStyle(.secondary)
                }
                List(items) { row($0) }
                if r.cut {
                    Text(L("Only the 50 most recently updated were read per search.", "Je Suche wurden nur die 50 zuletzt geänderten gelesen."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(minWidth: 520, minHeight: 320)
        .task { await load() }
        .sheet(item: $forward) { PRToSessionSheet(item: $0) }
    }

    private func row(_ i: PRInboxItem) -> some View {
        let name = "\(Demo.mask(i.repo)) #\(i.number)"
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Demo.mask(i.title)).lineLimit(2)
                Text(([name, Demo.mask(i.author)].filter { !$0.isEmpty } + i.reasons.map(PRInboxReport.text)).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            // Demo mode (screen sharing): the real page would show the real names.
            if !Demo.on {
                Button(L("Open", "Öffnen")) {
                    NSWorkspace.shared.open(i.url)
                    looked(i)
                }
                .accessibilityLabel(L("Open \(name)", "\(name) öffnen"))
            }
            Button(L("To a session …", "An eine Sitzung …")) { forward = i }
                .accessibilityLabel(L("Send the review comments of \(name) to a session", "Review-Kommentare von \(name) an eine Sitzung senden"))
            if i.reasons.contains(where: { if case .comments = $0 { return true }; return false }) {
                Button(L("Mark as read", "Als gelesen markieren")) { looked(i) }
                    .accessibilityLabel(L("Mark \(name) as read", "\(name) als gelesen markieren"))
            }
        }
    }

    /// The comments count as seen up to when the list was read; the row goes when nothing else asks for you.
    private func looked(_ i: PRInboxItem) {
        PRInboxSeen.mark(i.id, at: readAt)
        guard let n = report?.items.firstIndex(where: { $0.id == i.id }) else { return }
        report?.items[n].reasons.removeAll { if case .comments = $0 { return true }; return false }
        if report?.items[n].reasons.isEmpty == true { report?.items.remove(at: n) }
    }

    private func load() async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        if prs.pollable { Task { await prs.refresh() } }
        let at = Date()
        _ = PRInboxSeen.since("")   // the first opening counts, also with nothing open yet
        let r = await Tool.exec("/usr/bin/env", ["gh", "api", "graphql", "-f", "query=" + PRInboxReport.query], timeout: 60)
        // gh ends with 1 when one part failed (an organisation that wants SSO) and still prints what it read.
        if let parsed = PRInboxReport.parse(r.out, since: { PRInboxSeen.since($0) }) {
            report = parsed; readAt = at; failed = false
        } else {
            failed = true
        }
    }
}
