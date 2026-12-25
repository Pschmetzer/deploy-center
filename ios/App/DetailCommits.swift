// The commits of a project's detail: live and newest, "Why not live?" and what goes live with the next deploy
// (IDEEN-74 B, items 480-541). The rules are in DetailCommitsLogic.swift. Nothing here starts a deploy by itself:
// the buttons open the same questions with Face ID as the action section.

import SwiftUI

/// Live and newest commit, one row each with title, short id and age; one row when they are the same (B499-B504).
struct CommitPairSection: View {
    let project: PhoneProject

    var body: some View {
        let p = project
        if p.liveSha != nil || p.headSha != nil || p.liveMsg != nil || p.headMsg != nil {
            Section(L("Commits", "Commits")) {
                // One clock, so "2 hours ago" stays true while the detail is open.
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    if DetailCommits.same(p.liveSha, p.headSha) {
                        CommitLine(label: L("Live = newest", "Live = neuester"), symbol: "checkmark.circle.fill", title: p.liveMsg ?? p.headMsg,
                                   sha: p.headSha ?? p.liveSha, at: p.headAt, repo: p.foreignRepo ? nil : p.repo)
                    } else {
                        if p.liveSha != nil || p.liveMsg != nil {
                            CommitLine(label: L("Live commit", "Live-Commit"), symbol: nil, title: p.liveMsg, sha: p.liveSha, at: nil, repo: p.foreignRepo ? nil : p.repo)
                        }
                        if p.headSha != nil || p.headMsg != nil {
                            CommitLine(label: L("Newest commit", "Neuester Commit"), symbol: nil, title: p.headMsg, sha: p.headSha, at: p.headAt, repo: p.foreignRepo ? nil : p.repo)
                        }
                    }
                }
            }
        }
    }
}

/// Label and short id on one line, the title below it (three lines at most), then its age. Long press copies.
private struct CommitLine: View {
    let label: String
    let symbol: String?
    let title: String?
    let sha: String?
    let at: Date?
    let repo: String?

    var body: some View {
        let url = DetailCommits.commitURL(repo: repo, sha: sha)
        let title = PrivacyMode.shownTitle(self.title)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                if let symbol { Image(systemName: symbol).foregroundStyle(Color.successText).accessibilityHidden(true) }
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let s = sha { Text(String(s.prefix(7))).font(.callout.monospaced()) }
            }
            if let t = title { Text(t).lineLimit(3) }
            if let d = at { Text(relative(d)).font(.caption).foregroundStyle(.secondary) }
        }
        // No text selection here: a long press opens this menu, also on iPad.
        .contextMenu { CommitMenu(title: title, sha: sha, url: url) }
        .accessibilityElement(children: .combine)
        .modifier(CommitActions(title: title, sha: sha, url: url))
    }
}

/// "Copy title", "Copy SHA", "Open on GitHub" (B519).
private struct CommitMenu: View {
    let title: String?
    let sha: String?
    let url: URL?
    var body: some View {
        if let t = title { Button { Clip.copy(t) } label: { Label(L("Copy title", "Titel kopieren"), systemImage: "doc.on.doc") } }
        if let s = sha { Button { Clip.copy(s) } label: { Label(L("Copy SHA", "SHA kopieren"), systemImage: "number") } }
        if let u = url { Link(destination: u) { Label(L("Open on GitHub", "Auf GitHub öffnen"), systemImage: "arrow.up.right.square") } }
        // Tickets and changes the title names (IDEEN-74 P 1084-1087); their addresses come from the MDM.
        ForEach(CommitTickets.refs(title, url).filter { $0.url != nil }, id: \.self) { r in
            if let u = r.url { Link(destination: u) { Label(TicketLinks.label(r), systemImage: "ticket") } }
        }
    }
}

/// The ticket references of a commit title; the repo for "#123" comes from the commit's GitHub address.
enum CommitTickets {
    static func refs(_ title: String?, _ commitURL: URL?) -> [TicketLinks.Ref] {
        guard let title, !title.isEmpty else { return [] }
        let c = ManagedConfig.current
        return TicketLinks.find(title, repo: TicketLinks.repo(fromCommitURL: commitURL), ticketBase: c.ticketBase, changeBase: c.changeBase)
    }
}

/// The same choices for VoiceOver, on the combined row.
private struct CommitActions: ViewModifier {
    let title: String?
    let sha: String?
    let url: URL?
    @Environment(\.openURL) private var openURL
    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: L("Copy title", "Titel kopieren")) { if let t = title { Clip.copy(t) } }
            .accessibilityAction(named: L("Copy SHA", "SHA kopieren")) { if let s = sha { Clip.copy(s) } }
            .accessibilityAction(named: L("Open on GitHub", "Auf GitHub öffnen")) { if let u = url { openURL(u) } }
            .accessibilityAction(named: L("Open the ticket", "Ticket öffnen")) { if let u = CommitTickets.refs(title, url).first(where: { $0.url != nil })?.url { openURL(u) } }
    }
}

/// "Why not live?" right under the status, with an icon for its reason and the next step as a button (B508-B510).
struct WhyNotLiveSection: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let project: PhoneProject
    /// Opens the "Resume the service?" question of the detail.
    let resume: () -> Void

    var body: some View {
        let p = project
        if let why = p.whyNotLive, let step = p.whyNotLiveStep {
            Section {
                Label { Text(why).font(.callout) } icon: { Image(systemName: step.symbol).foregroundStyle(color(step)) }
                switch step {
                case .log:
                    NavigationLink { BuildLogView(store: store, project: p, record: nil) } label: {
                        // With the likely cause in front, where one was read from a log before.
                        let cause = StatusCardText.cause(CauseMemo.get(p.key), failed: p.failed, hideNames: NameMask.on)
                        Label(cause.map { L("\($0) – open log", "\($0) – Log öffnen") } ?? L("Open the log", "Log öffnen"), systemImage: "doc.text.magnifyingglass")
                    }
                case .deploy:
                    if p.deployable {
                        Button { asks.deploy = p } label: { Label(L("Deploy …", "Deployen …"), systemImage: "paperplane") }
                            .prominentRow().disabled(!asks.canDeploy(p, store))
                    }
                case .resume:
                    if p.provider == .render {
                        Button(action: resume) { Label(RenderAction.resume.title, systemImage: RenderAction.resume.icon) }
                            .disabled(store.offline || store.running[p.key] != nil)
                    }
                case .wait, .elsewhere:
                    EmptyView()
                }
            } header: {
                Text(L("Why not live?", "Warum nicht live?"))
            }
        }
    }

    private func color(_ s: WhyNotLiveStep) -> Color {
        switch s {
        case .wait: return .activeText
        case .log: return .errorText
        case .resume: return .warningText
        case .elsewhere, .deploy: return .secondary
        }
    }
}

/// What goes live with the next deploy: risks first, who and how much, the commits, then the release notes (B511-B541).
struct PendingSection: View {
    let project: PhoneProject
    let titles: [String]
    let risks: [RiskHint]
    /// Where "Risk: high" in the status jumps to (B488).
    static let anchor = "pendingCommits"

    var body: some View {
        let p = project, info = p.pendingInfo
        let repo = p.foreignRepo ? nil : p.repo
        Section {
            // Each hint on its own line, before the commits: with 20 of them a footer would be out of sight (B532, B533).
            ForEach(Array(risks.enumerated()), id: \.offset) { _, r in
                Label(r.text, systemImage: r.symbol).font(.footnote).foregroundStyle(Color.warningText)
            }
            if let a = info?.authors, let line = DetailCommits.authorsLine(a.map { PrivacyMode.shownAuthor($0) }) {
                Label(line, systemImage: a.count > 1 ? "person.2" : "person").font(.footnote).foregroundStyle(.secondary)
            }
            if let i = info, let spoken = i.diffSpoken { DiffLine(info: i).accessibilityLabel(spoken) }
            if let info, !info.commits.isEmpty {
                let rows = info.commits.enumerated().map { ($0.element.rowId($0.offset), $0.element) }
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    ForEach(rows, id: \.0) { _, c in PendingCommitRow(commit: c, url: DetailCommits.commitURL(repo: repo, sha: c.sha)) }
                }
            } else if !NameMask.on {
                ForEach(Array(titles.enumerated()), id: \.offset) { _, t in
                    Text(t).font(.callout).textSelection(.enabled)
                }
            }
            // A row at the end, not a small icon in the upper-case header (B527); text or Markdown (B530).
            // Release notes are made of the titles and the name: none while names are hidden.
            if !NameMask.on { Menu {
                ShareLink(item: ReleaseNotes.text(name: p.shownName, titles: titles, info: info)) {
                    Label(L("As plain text", "Als Text"), systemImage: "text.alignleft")
                }.managedShare()
                ShareLink(item: ReleaseNotes.markdown(name: p.shownName, titles: titles, info: info)) {
                    Label(L("As Markdown (with short SHAs)", "Als Markdown (mit Kurz-SHAs)"), systemImage: "number")
                }.managedShare()
            } label: {
                Label(L("Share the release notes …", "Release-Notes teilen …"), systemImage: "square.and.arrow.up")
            } }
        } header: {
            Text(DetailCommits.goesLiveHeader(p.pendingCommits ?? titles.count, atLeast: p.pendingCapped))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let n = p.pendingCommits, n > titles.count {
                    Text(DetailCommits.olderNotShown(n - titles.count))
                    if let u = DetailCommits.compareURL(repo: repo, live: p.liveSha, head: p.headSha) {
                        Link(L("Show all on GitHub", "Alle auf GitHub zeigen"), destination: u)
                    }
                }
                if info == nil || info?.commits.isEmpty == true {
                    Text(L("Details (authors, times, size) need GitHub access.", "Details (Autoren, Zeiten, Umfang) brauchen Zugriff auf GitHub."))
                }
            }
        }
        .id(Self.anchor)
    }
}

/// "12 files, +340 −58" with the signs in green and red, like GitHub (B515); read aloud in words (B513).
private struct DiffLine: View {
    let info: PendingInfo
    var body: some View {
        let n = "\(info.files)\(info.filesCapped ? "+" : "")"
        Label {
            Text(L("\(n) files, ", "\(n) Dateien, "))
                + Text("+\(info.additions)").foregroundStyle(Color.successText)
                + Text(" −\(info.deletions)").foregroundStyle(Color.errorText)
        } icon: {
            Image(systemName: "plus.forwardslash.minus")
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}

/// One waiting commit: its type as a small tag, two lines of title (a tap shows all), author and age,
/// GitHub behind the arrow; long press copies (B516-B523).
private struct PendingCommitRow: View {
    let commit: PendingInfo.Commit
    let url: URL?
    @State private var open = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.callout).lineLimit(open ? nil : 2)
                Text(PrivacyMode.shownAuthor(commit.author) + (commit.at.map { " · " + relative($0) } ?? "")).font(.caption).foregroundStyle(.secondary)
                if let v = commit.verified {
                    Label(v ? L("Signature verified", "Signatur geprüft") : L("Not verified", "Nicht verifiziert"),
                          systemImage: v ? "checkmark.seal" : "seal").font(.caption).foregroundStyle(v ? Color.successText : Color.secondary)
                }
                let refs = CommitTickets.refs(PrivacyMode.shownTitle(commit.title), url)
                if !refs.isEmpty { Label(refs.map(\.id).joined(separator: " · "), systemImage: "ticket").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { open.toggle() }
            if let u = url {
                Link(destination: u) { Image(systemName: "arrow.up.right.square").frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("Open on GitHub", "Auf GitHub öffnen"))
            }
        }
        .contextMenu { CommitMenu(title: PrivacyMode.shownTitle(commit.title), sha: commit.sha, url: url) }
        .accessibilityElement(children: .combine)
        // VoiceOver opens the title as a tap does.
        .accessibilityAction { open.toggle() }
        .modifier(CommitActions(title: PrivacyMode.shownTitle(commit.title), sha: commit.sha, url: url))
    }

    private var title: Text {
        guard let shown = PrivacyMode.shownTitle(commit.title) else { return Text(L("Title hidden", "Titel verborgen")) }
        guard let cc = DetailCommits.conventional(shown) else { return Text(shown) }
        let tint: Color = cc.type.hasSuffix("!") ? .errorText : cc.type == "feat" ? .successText : cc.type == "fix" ? .activeText : .secondary
        return Text(cc.type + " ").font(.caption.monospaced().bold()).foregroundStyle(tint) + Text(cc.rest)
    }
}
