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
    @State private var mutedNotes = UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []
    @State private var renderAction: RenderAction?
    @State private var confirmAuto = false
    @State private var cardImage: Image?

    var body: some View {
        let p = project
        let busy = store.running[p.key] != nil
        List {
            Section {
                LabeledContent(L("Status", "Status")) {
                    // A deploy followed here shows its live state, like the row does (IDEEN-12 C9).
                    if let r = store.running[p.key] {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small).accessibilityHidden(true)
                            Text(PhoneProject.runningText(r) + (p.latestAt.flatMap { a in HistoryInsight.remaining(elapsed: Date().timeIntervalSince(a), typical: BuildTime.typical(HistoryCache.load(p.key) ?? [])) }.map { " · " + $0 } ?? ""))
                        }.foregroundStyle(Color.activeText)
                    } else {
                        HStack(spacing: 6) { Image(systemName: p.icon).accessibilityHidden(true); Text(p.stateText) }.foregroundStyle(p.tint)
                    }
                }
                LabeledContent(L("Platform", "Plattform"), value: p.provider.rawValue)
                // Vercel: only the Git link is read here (vercel.json or an ignore step can still skip a build).
                LabeledContent(p.provider == .vercel ? "Git" : L("Auto-deploy", "Auto-Deploy")) {
                    Text(p.provider == .vercel ? (p.autoDeploy ? L("connected: pushes can build", "verbunden: Pushes können bauen") : L("not connected", "nicht verbunden"))
                         : p.autoDeploy ? L("on: every push builds", "an: jeder Push baut") : L("off", "aus"))
                        .foregroundStyle(p.autoDeploy ? Color.warningText : .secondary)
                }
                // The repository names the project: not while "Hide names" is on.
                if let r = p.repo, !NameMask.on { LabeledContent(L("Repository", "Repository"), value: r + (p.branch.map { " · \($0)" } ?? "")) }
                if let h = p.otherHost { LabeledContent(L("Repository", "Repository"), value: L("on \(h): commits are not read (GitHub only)", "auf \(h): Commits werden nicht gelesen (nur GitHub)")) }
                if let d = p.shownDomain { LabeledContent(L("Domain", "Domain"), value: d) }
                if let n = p.openPRs { LabeledContent(L("Open PRs", "Offene PRs"), value: "\(n)" + (p.openPRsCapped ? "+" : "")) }
                if let d = p.oldestPendingAt, p.changed {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        LabeledContent(L("Waiting since", "Wartet seit"), value: relative(d))
                    }
                }
                if let d = p.liveAt {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        LabeledContent(L("Went live", "Live gegangen"), value: relative(d))
                    }
                }
                if p.building || p.failed, let d = p.latestAt {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        LabeledContent(L("Last build began", "Letzter Build begann"), value: relative(d))
                    }
                }
                if UserDefaults.standard.bool(forKey: "notify") {
                    Toggle(L("Notifications", "Mitteilungen"), isOn: Binding(get: { !mutedNotes.contains(p.key) }, set: { on in
                        mutedNotes.removeAll { $0 == p.key }
                        if !on { mutedNotes.append(p.key) }
                        UserDefaults.standard.set(mutedNotes, forKey: NoteChoice.mutedKey)
                    }))
                }
                // The Mac's rating of what waits (iPhone link); the phone cannot work it out itself.
                if p.changed, !store.demo, !store.ignoreLink, let s = store.autopilot, Date().timeIntervalSince(s.at) < AutopilotCard.staleAfter,
                   // The Mac names a Vercel project by its name, not by the API's id.
                   let rated = s.autopilot.risks?["\(p.provider.rawValue)/\(p.provider == .vercel ? p.name : p.id)"]?.split(separator: "|", maxSplits: 1), let level = rated.first {
                    Label((level == "red" ? L("Risk: high", "Risiko: hoch") : L("Risk: medium", "Risiko: mittel")) + (rated.count > 1 ? " · " + rated[1] : ""),
                          systemImage: level == "red" ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(level == "red" ? Color.errorText : Color.warningText)
                }
                if let e = p.fetchError { Text(e).font(.footnote).foregroundStyle(Color.errorText) }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if p.autoDeploy && p.provider == .vercel {
                        Text(L("To turn it off for Vercel use the Mac app or “deploys vercel off”: it disconnects Git and remembers the repository.",
                               "Bei Vercel schaltest du es in der Mac-App oder mit „deploys vercel off“ ab: Das trennt Git und merkt sich das Repository."))
                    }
                    if p.autoDeploy && p.provider == .render {
                        Text(L("Every push to \(p.branch ?? "the branch") builds and goes live, and each build can cost build minutes.",
                               "Jeder Push auf \(p.branch ?? "den Branch") baut und geht live, und jeder Build kann Build-Minuten kosten."))
                    }
                    if store.stale.contains(p.provider) {
                        Text(L("\(p.provider.rawValue) could not be reached just now. Showing the last state read.",
                               "\(p.provider.rawValue) war gerade nicht erreichbar. Gezeigt wird der zuletzt gelesene Stand."))
                    }
                }
            }
            Section(L("Commits", "Commits")) {
                if let m = p.headMsg { LabeledContent(L("Newest", "Neuester"), value: m) }
                if let m = p.liveMsg { LabeledContent(L("Live", "Live"), value: m) }
                // Both commits, so "SHA" is never ambiguous; long press copies the whole one.
                if let s = p.liveSha { ShaRow(label: L("Live commit", "Live-Commit"), sha: s) }
                if let s = p.headSha, s != p.liveSha { ShaRow(label: L("Newest commit", "Neuester Commit"), sha: s) }
            }
            .textSelection(.enabled)
            if !store.demo, let img = cardImage {
                Section { ShareLink(item: img, preview: SharePreview(p.shownName, image: img)) { Label(L("Share the status as a picture", "Status als Bild teilen"), systemImage: "photo") } }
            }
            if let why = p.whyNotLive { Section { Label(why, systemImage: "questionmark.circle").font(.callout) } header: { Text(L("Why not live?", "Warum nicht live?")) } }
            if p.changed, let titles = p.pendingTitles, !titles.isEmpty {
                Section {
                    if let a = p.pendingInfo?.authors, a.count > 1 { Label(L("\(a.count) authors", "\(a.count) Autoren") + ": " + a.prefix(3).joined(separator: ", "), systemImage: "person.2").font(.footnote).foregroundStyle(.secondary) }
                    if let d = p.pendingInfo?.diffText { Label(d, systemImage: "plus.forwardslash.minus").font(.footnote).foregroundStyle(.secondary) }
                    if let info = p.pendingInfo, !info.commits.isEmpty {
                        ForEach(Array(info.commits.enumerated()), id: \.offset) { _, c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title).font(.callout)
                                Text(c.author + (c.at.map { " · " + relative($0) } ?? "")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        ForEach(Array(titles.enumerated()), id: \.offset) { Text($0.element).font(.callout) }
                    }
                } header: {
                    HStack {
                        Text(L("Goes live with the next deploy", "Geht mit dem nächsten Deploy live"))
                        Spacer()
                        // The waiting commits as release notes, newest first.
                        ShareLink(item: p.shownName + "\n" + titles.map { "- " + $0 }.joined(separator: "\n")) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel(L("Share the release notes", "Release-Notes teilen"))
                    }
                } footer: {
                    let risks = RiskHint.hints(titles: titles, pending: p.pendingCommits, info: p.pendingInfo)
                    if !risks.isEmpty {
                        Label(risks.map(\.text).joined(separator: " "), systemImage: "exclamationmark.triangle").foregroundStyle(Color.warningText)
                    }
                    if let n = p.pendingCommits, n > titles.count {
                        Text(L("Newest first; \(n - titles.count) older not shown.", "Neueste zuerst; \(n - titles.count) ältere nicht gezeigt."))
                    }
                }
            }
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
                NavigationLink { DeployHistoryView(store: store, project: p) } label: {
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
            NoteSection(key: p.key).id(p.key)
            if !store.demo, let links = links(p), !links.isEmpty {
                Section(L("Open", "Öffnen")) { ForEach(links, id: \.1) { Link($0.0, destination: $0.1) } }
            }
            Section {
                Button {
                    asks.deploy = p
                } label: {
                    Label(p.failed ? L("Deploy the newest commit again …", "Neuesten Commit erneut deployen …") : L("Deploy the newest commit …", "Neuesten Commit deployen …"),
                          systemImage: "paperplane")
                }
                .disabled(!asks.canDeploy(p, store))
                // A build that a push started: watch it here for the end note and the Live Activity.
                if p.building, store.running[p.key] == nil, p.latestId != nil, !store.offline {
                    Button { Task { await store.followBuild(p) } } label: { Label(L("Follow the build", "Build verfolgen"), systemImage: "eye") }
                }
                if store.buildId(p) != nil && (p.building || store.running[p.key].map { !["rollback", "starting", "service"].contains($0) } == true) {
                    Button(role: .destructive) { confirmCancel = true } label: {
                        Label(L("Cancel the build …", "Build abbrechen …"), systemImage: "stop.circle")
                    }
                }
                Button(role: .destructive) {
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
            } footer: {
                let how = store.unlockName
                VStack(alignment: .leading, spacing: 4) {
                    if let why = p.deployBlocked(running: busy, offline: store.offline) {
                        Text(L("Deploy is off: ", "Deploy ist aus: ") + why)
                    }
                    Text(L("Each deploy, cancel, rollback and service change asks for \(how). It goes straight from this device to \(p.provider.rawValue).",
                           "Jeder Deploy, Abbruch, jedes Zurückrollen und jede Dienständerung fragt nach \(how). Es geht direkt von diesem Gerät an \(p.provider.rawValue)."))
                }
            }
        }
        .navigationTitle(p.shownName)
        .refreshable { await store.refreshByHand() }
        // With the app lock on, the project's name does not leave for other devices through Handoff.
        .userActivity(Spotlight.activity, isActive: !store.demo && !PhoneStore.hideNames && asks.deploy?.key != p.key) { a in
            a.title = p.shownName; a.userInfo = ["project": p.key]
            a.isEligibleForHandoff = true; a.isEligibleForSearch = false
            // A Mac continues with the project's dashboard in its browser (IDEEN-12 C35); nothing is started by it.
            a.webpageURL = p.dashboardURL
        }
        // While the deploy question is open, the other device continues with that question; it starts nothing by itself.
        .userActivity(Spotlight.deployActivity, isActive: !store.demo && !PhoneStore.hideNames && asks.deploy?.key == p.key) { a in
            a.title = p.shownName; a.userInfo = ["project": p.key]
            a.isEligibleForHandoff = true; a.isEligibleForSearch = false
            // A device without this type (the Mac today) still gets the dashboard in its browser.
            a.webpageURL = p.dashboardURL
        }
        .task(id: p.stateText + String(p.pendingCommits ?? -1)) { cardImage = StatusCard.image(p) }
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
