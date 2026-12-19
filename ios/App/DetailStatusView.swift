// The status section at the top of a project's detail (IDEEN-74 B, items 455-489). The rules are in DetailStatus.swift.

import SwiftUI

struct DetailStatusSection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @State private var mutedNotes = UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []
    @State private var typical: TimeInterval?
    @AppStorage("notify") private var notify = false

    var body: some View {
        let p = project
        Section {
            LabeledContent(L("Status", "Status")) { statusValue(p) }
            // The list can mute a project too: the open detail follows.
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                let now = UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []
                if now != mutedNotes { mutedNotes = now }
            }
            .task(id: p.key) { typical = BuildTime.typical(HistoryCache.load(p.key) ?? []) }
            LabeledContent(L("Platform", "Plattform")) {
                iconText(p.provider.rawValue, DetailStatus.platformSymbol(p.provider))
            }
            LabeledContent(L("Auto-deploy", "Auto-Deploy")) {
                let text = p.provider == .vercel
                    ? (p.autoDeploy ? L("on (Git connected): pushes can build", "an (Git verbunden): Pushes können bauen") : L("off (Git not connected)", "aus (Git nicht verbunden)"))
                    : (p.autoDeploy ? L("on: every push builds", "an: jeder Push baut") : L("off", "aus"))
                // The icon says it without the colour; the warning colour only where minutes are scarce.
                iconText(text, p.autoDeploy ? "bolt.fill" : "bolt.slash")
                    // The phone cannot know whether build minutes are scarce, so no alarm colour: the Mac's autopilot card warns about that.
                    .foregroundStyle(.primary)
            }
            // The repository names the project: not while "Hide names" is on.
            if let r = p.repo {
                if NameMask.on {
                    LabeledContent(L("Repository", "Repository"), value: L("hidden", "verborgen"))
                } else {
                    let rb = DetailStatus.repoAndBranch(r, p.branch)
                    LabeledContent(L("Repository", "Repository")) {
                        if let u = DetailStatus.repoURL(rb.repo) {
                            Link(rb.repo, destination: u).lineLimit(2).truncationMode(.middle)
                        } else { Text(rb.repo) }
                    }
                    .contextMenu {
                        Button { UIPasteboard.general.string = rb.repo } label: { Label(L("Copy", "Kopieren"), systemImage: "doc.on.doc") }
                        if let u = DetailStatus.repoURL(rb.repo) { Link(destination: u) { Label(L("Open on GitHub", "Auf GitHub öffnen"), systemImage: "arrow.up.right.square") } }
                    }
                    if let b = rb.branch { LabeledContent("Branch", value: b) }
                }
            }
            if let h = p.otherHost { LabeledContent(L("Host", "Host"), value: L("on \(h): commits are not read (GitHub only)", "auf \(h): Commits werden nicht gelesen (nur GitHub)")) }
            if let d = p.shownDomain {
                LabeledContent(L("Domain", "Domain")) {
                    if let u = URL(string: "https://" + d) { Link(d, destination: u).lineLimit(1).truncationMode(.middle) } else { Text(d).lineLimit(1).truncationMode(.middle) }
                }
                .contextMenu {
                    Button { UIPasteboard.general.string = "https://" + d } label: { Label(L("Copy URL", "URL kopieren"), systemImage: "doc.on.doc") }
                    Button { UIPasteboard.general.string = d } label: { Label(L("Copy the name", "Namen kopieren"), systemImage: "textformat") }
                }
            }
            if let n = p.openPRs {
                if p.repo != nil && p.branch != nil {
                    NavigationLink { PullListView(store: store, project: p) } label: {
                        LabeledContent(L("Open PRs", "Offene PRs"), value: "\(n)" + (p.openPRsCapped ? "+" : ""))
                    }
                    .accessibilityValue(DetailStatus.prCountSpoken(n, capped: p.openPRsCapped))
                } else {
                    LabeledContent(L("Open PRs", "Offene PRs"), value: "\(n)" + (p.openPRsCapped ? "+" : ""))
                        .accessibilityValue(DetailStatus.prCountSpoken(n, capped: p.openPRsCapped))
                }
            }
            // One clock for the three times, so they move together.
            if (p.oldestPendingAt != nil && p.changed) || p.liveAt != nil || ((p.building || p.failed) && p.latestAt != nil) {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    if let d = p.oldestPendingAt, p.changed {
                        timeRow(L("Waiting since", "Wartet seit"), d, now: ctx.date)
                            .foregroundStyle(PendingAge.level(d, now: ctx.date) == .stale ? Color.warningText : .primary)
                    }
                    if let d = p.liveAt { timeRow(L("Live for", "Live seit"), d, now: ctx.date) }
                    if p.building || p.failed, let d = p.latestAt { timeRow(L("Last build began", "Letzter Build begann"), d, now: ctx.date) }
                }
            }
            if notify {
                Toggle(L("Notifications", "Mitteilungen"), isOn: Binding(get: { !mutedNotes.contains(p.key) }, set: { on in
                    mutedNotes.removeAll { $0 == p.key }
                    if !on { mutedNotes.append(p.key) }
                    UserDefaults.standard.set(mutedNotes, forKey: NoteChoice.mutedKey)
                }))
                .sensoryFeedback(.selection, trigger: mutedNotes)
            } else {
                LabeledContent(L("Notifications", "Mitteilungen"), value: L("off (see Settings)", "aus (siehe Einstellungen)"))
            }
            // The Mac's rating of what waits (iPhone link); the phone cannot work it out itself.
            if p.changed, !store.demo, !store.ignoreLink, let s = store.autopilot,
               let rated = DetailStatus.risk(risks: s.autopilot.risks, key: DetailStatus.riskKey(provider: p.provider, name: p.name, id: p.id), noteAt: s.at, staleAfter: AutopilotCard.staleAfter) {
                let high = rated.level == "red"
                Label(L("From your Mac: ", "Vom Mac: ") + (high ? L("Risk: high", "Risiko: hoch") : L("Risk: medium", "Risiko: mittel")) + (rated.reason.map { " · " + $0 } ?? ""),
                      systemImage: high ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(high ? Color.errorText : Color.warningText)
            }
            if let e = p.fetchError {
                Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.errorText)
                Button(L("Try again", "Erneut versuchen")) { Task { await store.refreshByHand() } }.font(.footnote)
            }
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
                if p.openPRsCapped { Text(L("GitHub counts up to 100 open pull requests here.", "GitHub zählt hier bis zu 100 offene Pull Requests.")) }
                if store.stale.contains(p.provider) {
                    Text(L("\(p.provider.rawValue) could not be reached just now. Showing the last state read.",
                           "\(p.provider.rawValue) war gerade nicht erreichbar. Gezeigt wird der zuletzt gelesene Stand."))
                }
            }
        }
        .labeledContentStyle(StackedWhenLarge())
    }

    /// A small icon before a value: Label would draw it large inside LabeledContent.
    private func iconText(_ text: String, _ symbol: String) -> some View {
        HStack(spacing: 6) { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true); Text(text) }
    }

    private func timeRow(_ title: String, _ d: Date, now: Date) -> some View {
        LabeledContent(title) { Text(DetailStatus.span(now.timeIntervalSince(d))) }
            .contextMenu { Text(d.formatted(date: .abbreviated, time: .shortened)) }
            .accessibilityHint(d.formatted(date: .abbreviated, time: .shortened))
    }

    @ViewBuilder private func statusValue(_ p: PhoneProject) -> some View {
        // A deploy followed here shows its live state, like the row does (IDEEN-12 C9).
        if let r = store.running[p.key] {
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                let elapsed = p.latestAt.map { ctx.date.timeIntervalSince($0) }
                let left = elapsed.flatMap { HistoryInsight.remaining(elapsed: $0, typical: typical) }
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        Text(PhoneProject.runningText(r) + (left.map { " · " + $0 } ?? ""))
                    }
                    if let f = elapsed.flatMap({ DetailStatus.progress(elapsed: $0, typical: typical) }) {
                        ProgressView(value: f).frame(maxWidth: 140).accessibilityHidden(true)
                    }
                    SlowAnnouncer(slow: elapsed.map { DetailStatus.slow(elapsed: $0, typical: typical) } ?? false, text: left ?? "")
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L("Building", "Baut") + ", " + PhoneProject.runningText(r) + (left.map { ", " + $0 } ?? ""))
            }
            .foregroundStyle(Color.activeText)
        } else {
            // Icon and word both say the state; the colour only adds to it.
            iconText(p.stateText, p.icon).foregroundStyle(p.tint)
        }
    }
}

/// Says "taking longer than usual" once when a build turns slow; shows nothing.
private struct SlowAnnouncer: View {
    let slow: Bool
    let text: String
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: slow) { _, now in if now { AccessibilityNotification.Announcement(text).post() } }
    }
}

/// Label above value from the accessibility sizes on, so a long value is not squeezed (IDEEN-74 B461).
struct StackedWhenLarge: LabeledContentStyle {
    @Environment(\.dynamicTypeSize) private var type
    func makeBody(configuration: Configuration) -> some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                configuration.label.font(.footnote).foregroundStyle(.secondary)
                configuration.content
            }
        } else {
            HStack(alignment: .firstTextBaseline) { configuration.label; Spacer(minLength: 12); configuration.content.multilineTextAlignment(.trailing) }
        }
    }
}
