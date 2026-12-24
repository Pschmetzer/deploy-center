// The details of one project.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct ProjectDetail: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let project: PhoneProject
    @State private var confirmCancel = false
    @State private var renderAction: RenderAction?
    @State private var confirmAuto = false
    @State private var width: CGFloat = 0
    /// Counts pulls to refresh, for the haptic at their end.
    @State private var refreshes = 0

    var body: some View {
        let p = project
        // Worked out once per drawing, not in the footer of each pass (B531).
        let titles = p.changed ? (p.pendingTitles ?? []) : []
        let risks = titles.isEmpty ? [] : RiskHint.hints(titles: titles, pending: p.pendingCommits, info: p.pendingInfo)
        let look = p.changed ? p.pendingInfo?.worthALook(pending: p.pendingCommits) ?? [] : []
        ScrollViewReader { proxy in
        List {
            // An old state is a banner on top, with the time it was read, not a line in a footer (B496, B497).
            if store.offline && !store.demo {
                Section {
                    Label(DetailCommits.offlineText(readAt: store.loadedAt), systemImage: "wifi.slash")
                        .font(.callout).foregroundStyle(Color.warningText)
                }
            } else if store.stale.contains(p.provider) {
                Section {
                    Label(DetailCommits.staleText(provider: p.provider.rawValue, readAt: Background.providerTimes[p.provider.rawValue]), systemImage: "wifi.exclamationmark")
                        .font(.callout).foregroundStyle(Color.warningText)
                }
            }
            // The answer to the most important question comes first (B508), with its button: below the facts it was out of sight.
            WhyNotLiveSection(store: store, asks: asks, project: p) { renderAction = .resume }
            DetailStatusSection(store: store, project: p, showPending: {
                withAnimation { proxy.scrollTo(PendingSection.anchor, anchor: .top) }
            }, toggleAuto: { confirmAuto = true })
            CommitPairSection(project: p)
            if p.repo != nil && p.headSha != nil && !p.foreignRepo { TagSection(store: store, project: p).id(p.key + (p.headSha ?? "")) }
            SupplySection(store: store, project: p)
            if !look.isEmpty {
                Section(L("Worth a look", "Ansehen lohnt sich")) {
                    ForEach(look, id: \.self) { Label($0, systemImage: "eye").font(.callout) }
                }
            }
            if !titles.isEmpty { PendingSection(project: p, titles: titles, risks: risks) }
            Section(L("Deploys", "Deploys")) {
                if let o = store.lastOwn[p.key] {
                    Label(L("Last own deploy: ", "Letzter eigener Deploy: ") + o.text + " · "
                          + o.at.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)),
                          systemImage: o.ok ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(o.ok ? Color.secondary : Color.red)
                }
                if p.failed {
                    NavigationLink { BuildLogView(store: store, project: p, record: nil) } label: {
                        Label(L("Why it failed (log)", "Warum es fehlschlug (Log)"), systemImage: "exclamationmark.bubble")
                    }
                }
                NavigationLink { DeployHistoryView(store: store, project: p, deploy: deployAsk(p)) } label: {
                    Label(L("History", "Verlauf"), systemImage: "clock.arrow.circlepath")
                }
                NavigationLink { EnvNamesView(store: store, project: p) } label: {
                    Label(L("Environment variables", "Umgebungsvariablen"), systemImage: "key")
                }
                if p.repo != nil && p.branch != nil {
                    NavigationLink { PullListView(store: store, project: p) } label: {
                        Label(L("Pull requests", "Pull Requests"), systemImage: "arrow.triangle.pull")
                    }
                }
                if p.provider == .vercel {
                    NavigationLink { PreviewListView(store: store, project: p) } label: {
                        Label(L("Previews", "Vorschauen"), systemImage: "eye.square")
                    }
                }
            }
            IncidentSection(store: store, asks: asks, project: p).id("incident-" + p.key)
            NoteSection(key: p.key).id(p.key)
            if !store.demo, let links = links(p), !links.isEmpty {
                Section(L("Open", "Öffnen")) { ForEach(links, id: \.1) { Link($0.0, destination: $0.1) } }
            }
            DetailActionSection(store: store, asks: asks, project: p, confirmCancel: $confirmCancel, renderAction: $renderAction)
        }
        // The same grouped look in the iPad's detail column as on the iPhone.
        .listStyle(.insetGrouped)
        // VoiceOver's rotor jumps straight to the actions at the bottom.
        .accessibilityRotor(L("Actions", "Aktionen")) {
            AccessibilityRotorEntry(L("Deploy", "Deployen"), id: DetailActionSection.deployRow) { proxy.scrollTo(DetailActionSection.deployRow) }
            AccessibilityRotorEntry(L("Roll back", "Zurückrollen"), id: DetailActionSection.rollbackRow) { proxy.scrollTo(DetailActionSection.rollbackRow) }
            if DetailActionSection.canCancel(p, store) {
                AccessibilityRotorEntry(L("Cancel the build", "Build abbrechen"), id: DetailActionSection.cancelRow) { proxy.scrollTo(DetailActionSection.cancelRow) }
            }
        }
        .contentMargins(.horizontal, AdaptiveLayout.readableMargin(width), for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle(p.shownName)
        .navigationBarTitleDisplayMode(.inline)
        // Sharing lives where iOS keeps it (B505), in the demo too: its data is made up (B506), with the state as text beside the picture (B507).
        .toolbar {
            ToolbarItem(placement: .principal) { DetailTitle(project: p, demo: store.demo) }
            // The picture is made when the button is tapped, not on every change (IDEEN-74 B 587, 1047).
            ToolbarItem(placement: .primaryAction) { StatusCardShare(project: p) }
        }
        .refreshable { await store.refreshByHand(); refreshes += 1 }
        // The pull is felt when it ends: an error when this project's provider could not be read.
        .sensoryFeedback(trigger: refreshes) { _, _ -> SensoryFeedback? in
            Haptics.on ? (store.offline || store.stale.contains(p.provider) ? .error : .success) : nil
        }
        .userActivity(Spotlight.activity, isActive: !store.demo && asks.deploy?.key != p.key) { a in
            handoff(a, p)
            a.title = (a.title ?? "") + " – " + p.stateText
        }
        // While the deploy question is open, the other device continues with that question; it starts nothing by itself.
        .userActivity(Spotlight.deployActivity, isActive: !store.demo && asks.deploy?.key == p.key) { handoff($0, p) }
        .modifier(DetailDialogs(store: store, project: p, confirmCancel: $confirmCancel, renderAction: $renderAction, confirmAuto: $confirmAuto))
        }
    }

    private func deployAsk(_ p: PhoneProject) -> (() -> Void)? {
        guard asks.canDeploy(p, store) else { return nil }
        return { asks.deploy = p }
    }

    /// What another device gets. With the app lock or masked names, the project's name does not leave: the key,
    /// a stand-in title and no dashboard address (it can carry the name).
    private func handoff(_ a: NSUserActivity, _ p: PhoneProject) {
        let hidden = PhoneStore.hideNames
        a.title = hidden ? NameMask.alias(p.key) : p.shownName
        a.userInfo = ["project": p.key]
        a.isEligibleForHandoff = true; a.isEligibleForSearch = false
        // A Mac continues with the project's dashboard in its browser (IDEEN-12 C35); nothing is started by it.
        a.webpageURL = hidden ? nil : p.dashboardURL
    }

    private func links(_ p: PhoneProject) -> [(String, URL)]? {
        var out: [(String, URL)] = []
        if let d = p.shownDomain, let u = DetailStatus.domainURL(d) { out.append((d, u)) }
        if let u = p.dashboardURL { out.append((p.provider == .vercel ? L("Vercel dashboard", "Vercel-Dashboard") : L("Render dashboard", "Render-Dashboard"), u)) }
        return out + DetailCommits.gitHubLinks(p, name: p.shownName)
    }
}
