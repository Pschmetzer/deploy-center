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
    @State private var showHow = false
    @State private var width: CGFloat = 0

    var body: some View {
        let p = project
        let busy = store.running[p.key] != nil
        // Worked out once per drawing, not in the footer of each pass (B531).
        let titles = p.changed ? (p.pendingTitles ?? []) : []
        let risks = titles.isEmpty ? [] : RiskHint.hints(titles: titles, pending: p.pendingCommits, info: p.pendingInfo)
        let look = p.changed ? p.pendingInfo?.worthALook(pending: p.pendingCommits) ?? [] : []
        ScrollViewReader { proxy in
        List {
            // An old state is a banner on top, with the time it was read, not a line in a footer (B496, B497).
            if store.stale.contains(p.provider) {
                Section {
                    Label(DetailCommits.staleText(provider: p.provider.rawValue, readAt: Background.providerTimes[p.provider.rawValue]), systemImage: "wifi.exclamationmark")
                        .font(.callout).foregroundStyle(Color.warningText)
                }
            }
            // The answer to the most important question comes first (B508), with its button: below the facts it was out of sight.
            WhyNotLiveSection(store: store, asks: asks, project: p) { renderAction = .resume }
            DetailStatusSection(store: store, project: p, showPending: {
                withAnimation { proxy.scrollTo(PendingSection.anchor, anchor: .top) }
            })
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
            Section {
                Button {
                    asks.deploy = p
                } label: {
                    HStack {
                        if busy { ProgressView() } else { Image(systemName: "paperplane") }
                        Text(p.failed ? L("Deploy the newest commit again …", "Neuesten Commit erneut deployen …") : L("Deploy the newest commit …", "Neuesten Commit deployen …"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!asks.canDeploy(p, store))
                Button {
                    asks.askRollback(p, store)
                } label: {
                    HStack {
                        Label(L("Roll back …", "Zurückrollen …"), systemImage: "arrow.uturn.backward")
                        if asks.finding == p.key { Spacer(); ProgressView() }
                    }
                }
                .disabled(!asks.canRollBack(p, store))
                if p.provider == .render {
                    ForEach(p.paused ? [RenderAction.resume] : [.restart, .suspend], id: \.self) { a in
                        Button(role: a == .suspend ? .destructive : nil) { renderAction = a } label: { Label(a.title, systemImage: a.icon) }
                            .disabled(busy || p.building || store.offline)
                    }
                    Button { confirmAuto = true } label: {
                        Label(p.autoDeploy ? L("Turn off auto-deploy …", "Auto-Deploy abschalten …") : L("Turn on auto-deploy …", "Auto-Deploy einschalten …"),
                              systemImage: p.autoDeploy ? "bolt.slash" : "bolt")
                    }
                    .disabled(busy || p.paused || store.offline)
                }
                // A build that a push started: watch it here for the end note and the Live Activity.
                if p.building, store.running[p.key] == nil, p.latestId != nil, !store.offline {
                    Button { Task { await store.followBuild(p) } } label: { Label(L("Follow the build", "Build verfolgen"), systemImage: "eye") }
                }
                if store.buildId(p) != nil && (p.building || store.running[p.key].map { !["rollback", "starting", "service"].contains($0) } == true) {
                    Button(role: .destructive) { Haptics.warning(); confirmCancel = true } label: {
                        Label(L("Cancel the build …", "Build abbrechen …"), systemImage: "stop.circle")
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let why = p.deployBlocked(running: busy, offline: store.offline) {
                        Text(L("Deploy is off: ", "Deploy ist aus: ") + why)
                    }
                    Button { showHow = true } label: { Label(L("How it is confirmed", "So wird bestätigt"), systemImage: "info.circle") }
                        .buttonStyle(.borderless)
                        .popover(isPresented: $showHow) {
                            Text(L("Each deploy, cancel, rollback and service change asks for \(store.unlockName). It goes straight from this device to \(p.provider.rawValue).",
                                   "Jeder Deploy, Abbruch, jedes Zurückrollen und jede Dienständerung fragt nach \(store.unlockName). Es geht direkt von diesem Gerät an \(p.provider.rawValue)."))
                                .font(.callout).fixedSize(horizontal: false, vertical: true).padding().frame(idealWidth: 300).presentationCompactAdaptation(.popover)
                        }
                }
            }
        }
        .contentMargins(.horizontal, AdaptiveLayout.readableMargin(width), for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle(p.shownName)
        // Sharing lives where iOS keeps it (B505), in the demo too: its data is made up (B506), with the state as text beside the picture (B507).
        .toolbar {
            // The picture is made when the button is tapped, not on every change (IDEEN-74 B 587, 1047).
            ToolbarItem(placement: .primaryAction) { StatusCardShare(project: p) }
        }
        .refreshable { await store.refreshByHand() }
        .userActivity(Spotlight.activity, isActive: !store.demo && asks.deploy?.key != p.key) { handoff($0, p) }
        // While the deploy question is open, the other device continues with that question; it starts nothing by itself.
        .userActivity(Spotlight.deployActivity, isActive: !store.demo && asks.deploy?.key == p.key) { handoff($0, p) }
        .confirmationDialog(renderAction.map { $0.title.replacingOccurrences(of: " …", with: "?") } ?? "",
                            isPresented: Binding(get: { renderAction != nil }, set: { if !$0 { renderAction = nil } }), titleVisibility: .visible) {
            Button(renderAction?.title.replacingOccurrences(of: " …", with: "") ?? "", role: renderAction == .suspend ? .destructive : nil) {
                if let a = renderAction { Task { await store.serviceAction(p, a) } }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(renderAction == .suspend ? L("The service stops answering until it is resumed. Visitors get an error page.", "Der Dienst antwortet nicht mehr, bis er fortgesetzt wird. Besucher sehen eine Fehlerseite.")
                 : renderAction == .restart ? L("The live deploy starts again; nothing is built. It may be unreachable for a few seconds.", "Der Live-Deploy startet neu; gebaut wird nichts. Er kann ein paar Sekunden nicht erreichbar sein.")
                 : L("The service starts again with its last deploy.", "Der Dienst startet wieder mit seinem letzten Deploy."))
        }
        .confirmationDialog(p.autoDeploy ? L("Turn off auto-deploy of \(p.shownName)?", "Auto-Deploy von \(p.shownName) abschalten?")
                                         : L("Turn on auto-deploy of \(p.shownName)?", "Auto-Deploy von \(p.shownName) einschalten?"),
                            isPresented: $confirmAuto, titleVisibility: .visible) {
            Button(p.autoDeploy ? L("Turn off", "Abschalten") : L("Turn on", "Einschalten")) { Task { await store.setAutoDeploy(p, on: !p.autoDeploy) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(p.autoDeploy ? L("Pushes no longer build; you deploy by hand. This is the setting that saves build minutes.", "Pushes bauen nicht mehr; du deployst von Hand. So sparst du Build-Minuten.")
                 : L("Every push builds and goes live again (Render: On Commit).", "Jeder Push baut wieder und geht live (Render: On Commit)."))
        }
        .confirmationDialog(L("Cancel the build of \(p.shownName)?", "Build von \(p.shownName) abbrechen?"), isPresented: $confirmCancel, titleVisibility: .visible) {
            Button(L("Cancel the build", "Build abbrechen"), role: .destructive) { Task { await store.cancelBuild(p) } }
            Button(L("Keep building", "Weiterbauen"), role: .cancel) {}
        } message: {
            Text(L("What is live stays live. Build minutes used so far still count.", "Was live ist, bleibt live. Bisher verbrauchte Build-Minuten zählen trotzdem."))
        }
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
        if let d = p.shownDomain, let u = URL(string: "https://" + d) { out.append((d, u)) }
        if let u = p.dashboardURL { out.append((p.provider == .vercel ? L("Vercel dashboard", "Vercel-Dashboard") : L("Render dashboard", "Render-Dashboard"), u)) }
        if let r = p.repo, let u = URL(string: "https://github.com/" + r) {
            // An idea on the go: GitHub's own form, nothing is sent from here.
            if !p.foreignRepo, let n = URL(string: u.absoluteString + "/issues/new") { out.append((L("New GitHub issue", "Neues GitHub-Issue"), n)) }
            if let s = p.headSha, let c = URL(string: u.absoluteString + "/commit/" + s) { out.append((L("Newest commit on GitHub", "Neuester Commit auf GitHub"), c)) }
            if let l = p.liveSha, let h = p.headSha, l != h, let c = URL(string: u.absoluteString + "/compare/\(l)...\(h)") {
                out.append((L("Compare live with newest on GitHub", "Live mit neuestem Stand vergleichen (GitHub)"), c))
            }
            if (p.openPRs ?? 0) > 0, let c = URL(string: u.absoluteString + "/pulls") {
                out.append((L("Open pull requests on GitHub", "Offene Pull Requests auf GitHub"), c))
            }
        }
        return out
    }
}
