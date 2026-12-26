// The links of a project's detail: history, logs, variables, pull requests and previews, and the pages that open outside.

import SwiftUI

/// "More": everything about the project that has a screen of its own.
struct DetailMoreSection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    /// Opens the deploy question from the history; nil when it cannot.
    let deploy: (() -> Void)?

    var body: some View {
        let p = project
        let history = HistoryCache.load(p.key) ?? []
        Section {
            if let o = store.lastOwn[p.key] {
                let text = Label(L("Last own deploy: ", "Letzter eigener Deploy: ") + o.text + " · " + relative(o.at),
                                 systemImage: o.ok ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(o.ok ? Color.secondary : Color.errorText)
                // Without that deploy's record only the newest log can be shown, and only if it is the same one.
                let record = history.first { $0.id == o.id }
                if record != nil || o.id == p.latestId {
                    NavigationLink { BuildLogView(store: store, project: p, record: record) } label: { text }
                } else { text }
            }
            // A failed build has its log link on top, in "Why not live?".
            if p.whyNotLiveStep != .log && (p.latestId ?? p.liveId) != nil {
                NavigationLink { BuildLogView(store: store, project: p, record: nil) } label: {
                    Label(L("Build log", "Build-Log"), systemImage: "doc.text")
                }
            }
            NavigationLink { DeployHistoryView(store: store, project: p, deploy: deploy) } label: {
                HStack {
                    Label(L("History", "Verlauf"), systemImage: "clock.arrow.circlepath")
                    Spacer()
                    dots(Array(history.prefix(3)))
                }
            }
            NavigationLink { EnvNamesView(store: store, project: p) } label: {
                Label(L("Environment variables", "Umgebungsvariablen"), systemImage: "key")
            }
            .badge(changedVariables(p) ? Text(L("changed recently", "kürzlich geändert")) : nil)
            if p.repo != nil {
                if p.branch != nil {
                    let n = p.openPRs ?? 0
                    NavigationLink { PullListView(store: store, project: p) } label: { pullLabel }
                        .badge(n > 0 ? Text(verbatim: p.openPRsCapped ? "\(n)+" : "\(n)") : nil)
                } else {
                    pullLabel.foregroundStyle(.secondary).badge(Text(L("Branch unknown", "Branch unbekannt")))
                }
            }
            if p.provider == .vercel {
                NavigationLink { PreviewListView(store: store, project: p) } label: {
                    Label(L("Previews", "Vorschauen"), systemImage: "eye.square")
                }
            }
        } header: { Text(L("More", "Mehr")) } footer: {
            if p.provider == .render { Text(L("Previews are listed for Vercel only.", "Vorschauen gibt es hier nur für Vercel.")) }
            else { TermHelp(term: .preview) }
        }
    }

    private var pullLabel: some View { Label(L("Pull requests", "Pull Requests"), systemImage: "arrow.triangle.pull") }

    private func changedVariables(_ p: PhoneProject) -> Bool {
        !HistoryInsight.recentEnvChanges(EnvNameCache.get(p.key)?.names ?? []).isEmpty
    }

    /// The last three deploys as coloured points, the newest first.
    @ViewBuilder private func dots(_ records: [DeployRecord]) -> some View {
        if !records.isEmpty {
            HStack(spacing: 4) {
                ForEach(records) { r in
                    Circle().fill(r.failed ? Color.errorText : r.wasLive ? Color.successText : Color.secondary).frame(width: 8, height: 8)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(records.map { PhoneProject.stateWord($0.state) }.joined(separator: ", "))
        }
    }
}

/// "Open": the domain, the dashboard and GitHub, each with its icon, "Copy link" and "Share".
struct DetailOpenSection: View {
    let project: PhoneProject
    /// The settings switch: dashboards and GitHub in a sheet inside the app.
    static let inAppKey = "linksInApp"
    @AppStorage(DetailOpenSection.inAppKey) private var inApp = false
    @State private var sheet: InAppLink?

    var body: some View {
        let links = links(project)
        if !links.isEmpty {
            Section(L("Open", "Öffnen")) {
                ForEach(links, id: \.title) { l in
                    row(l)
                        .contextMenu {
                            // These addresses can carry the project's name: not handed out while "Hide names" is on.
                            if !NameMask.on {
                                Button { Clip.copy(l.url.absoluteString) } label: { Label(L("Copy link", "Link kopieren"), systemImage: "doc.on.doc") }
                                ShareLink(item: l.url) { Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up") }.managedShare()
                            }
                        }
                }
            }
            .sheet(item: $sheet) { SafariView(url: $0.url).ignoresSafeArea() }
        }
    }

    private struct Page { let title: String; let url: URL; let icon: String }

    @ViewBuilder private func row(_ l: Page) -> some View {
        let label = HStack {
            Label(l.title, systemImage: l.icon)
            Spacer()
            Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        // The project's own domain stays in Safari, where the person is signed in to it.
        if inApp && l.url.scheme == "https" && ["vercel.com", "dashboard.render.com", "github.com"].contains(l.url.host ?? "") {
            Button { sheet = InAppLink(url: l.url) } label: { label }
        } else {
            Link(destination: l.url) { label }
        }
    }

    private func links(_ p: PhoneProject) -> [Page] {
        var out: [Page] = []
        if let d = p.shownDomain, let u = DetailStatus.domainURL(d) { out.append(Page(title: d, url: u, icon: "globe")) }
        if let u = p.dashboardURL {
            out.append(Page(title: p.provider == .vercel ? L("Vercel dashboard", "Vercel-Dashboard") : L("Render dashboard", "Render-Dashboard"), url: u,
                            icon: "rectangle.on.rectangle"))
        }
        return out + DetailCommits.gitHubLinks(p, name: p.shownName).map {
            Page(title: $0.0, url: $0.1, icon: $0.1.path.hasSuffix("/issues/new") ? "ladybug" : "arrow.triangle.branch")
        }
    }
}
