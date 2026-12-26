// The status section at the top of a project's detail (IDEEN-74 B, items 455-497). The rules are in DetailStatus.swift.

import SwiftUI

struct DetailStatusSection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    /// Jumps to the waiting commits; set by the detail (B488).
    var showPending: (() -> Void)? = nil
    /// Opens the detail's question before auto-deploy changes; the switch itself never flips on its own.
    var toggleAuto: () -> Void = {}
    @State private var mutedNotes = UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []
    @State private var typical: TimeInterval?
    @State private var records: [DeployRecord] = []
    @State private var hiddenUntil: Date?
    @State private var rolling: Vercel.RollingRelease?
    @State private var askAdvance: Vercel.RollingRelease?
    @State private var askAbort: Vercel.RollingRelease?
    @AppStorage("notify") private var notify = false
    /// Briefly true when a build watched on this screen went live.
    @State private var justLive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = project
        Section {
            LabeledContent(L("Status", "Status")) { statusValue(p) }
            .listRowBackground(justLive ? Color.successText.opacity(0.18) : nil)
            .animation(reduceMotion ? nil : .easeInOut, value: justLive)
            .onChange(of: p.building) { was, now in
                guard was, !now else { return }
                // A followed deploy ends with its own spoken note.
                if store.running[p.key] == nil { AccessibilityNotification.Announcement(p.shownName + ": " + p.stateText).post() }
                guard !p.failed, !p.canceled else { return }
                justLive = true
                Task { try? await Task.sleep(for: .seconds(2)); justLive = false }
            }
            // The list can mute a project too: the open detail follows.
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                let now = UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []
                if now != mutedNotes { mutedNotes = now }
                let until = Snooze.active()[p.key]
                if until != hiddenUntil { hiddenUntil = until }
            }
            .task(id: p.key) {
                records = HistoryCache.load(p.key) ?? []
                typical = BuildTime.typical(records)
                hiddenUntil = Snooze.active()[p.key]
            }
            // Canary: part of the visitors still get the build before. A new build or deploy asks again.
            .task(id: "\(p.key) \(p.liveId ?? "") \(p.latestState ?? "")") {
                rolling = nil
                rolling = await store.rollingRelease(p)
            }
            // A new deploy or a new state: the cache rarely holds it yet, so the host's history is read again.
            .onChange(of: "\(p.liveId ?? "") \(p.latestState ?? "")") {
                Task {
                    guard let r = await store.history(p, quiet: true) else { return }
                    records = r
                    typical = BuildTime.typical(r)
                }
            }
            if let rolling { rollingRows(rolling, p) }
            LabeledContent(L("Platform", "Plattform")) {
                iconText(DetailStatus.platformText(p.provider, kind: p.kind), DetailStatus.platformSymbol(p.provider))
            }
            // No alarm colour: the phone cannot know whether build minutes are scarce, the Mac's autopilot card warns about that.
            Toggle(isOn: Binding(get: { p.autoDeploy }, set: { _ in toggleAuto() })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Auto-deploy", "Auto-Deploy"))
                    Text(p.provider == .vercel
                         ? (p.autoDeploy ? L("on (Git connected): pushes can build", "an (Git verbunden): Pushes können bauen") : L("off (Git not connected)", "aus (Git nicht verbunden)"))
                         : (p.autoDeploy ? L("on: every push builds", "an: jeder Push baut") : L("off", "aus")))
                        .font(.footnote).foregroundStyle(.secondary)
                    // Vercel is switched by disconnecting Git, which the Mac app does and remembers the repository for.
                    if p.provider == .vercel { Text(L("Change it in the Mac app only.", "Nur in der Mac-App änderbar.")).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .disabled(p.provider == .vercel || p.paused || store.offline || store.running[p.key] != nil)
            // The repository names the project: not while "Hide names" is on.
            if let r = p.repo {
                if NameMask.on {
                    LabeledContent(L("Repository", "Repository"), value: L("hidden", "verborgen"))
                } else {
                    let rb = DetailStatus.repoAndBranch(r, p.branch)
                    LabeledContent(L("Repository", "Repository")) {
                        if let u = DetailStatus.repoURL(rb.repo) {
                            Link(rb.repo, destination: u).lineLimit(2).truncationMode(.middle)
                        } else { Text(rb.repo).lineLimit(2).truncationMode(.middle) }
                    }
                    .contextMenu {
                        Button { Clip.copy(rb.repo) } label: { Label(L("Copy", "Kopieren"), systemImage: "doc.on.doc") }
                        if let u = DetailStatus.repoURL(rb.repo) { Link(destination: u) { Label(L("Open on GitHub", "Auf GitHub öffnen"), systemImage: "arrow.up.right.square") } }
                    }
                    if let b = rb.branch { LabeledContent("Branch", value: b) }
                }
            }
            if let h = p.otherHost { LabeledContent(L("Git host", "Git-Host"), value: L("on \(h): commits are not read (GitHub only)", "auf \(h): Commits werden nicht gelesen (nur GitHub)")) }
            if let d = p.shownDomain {
                let u = DetailStatus.domainURL(d), more = p.shownMoreDomains
                LabeledContent(L("Domain", "Domain")) {
                    HStack(spacing: 6) {
                        if let u { Link(d, destination: u).lineLimit(1).truncationMode(.middle) } else { Text(d).lineLimit(1).truncationMode(.middle) }
                        if !more.isEmpty {
                            Text("+\(more.count)").foregroundStyle(.secondary)
                                .accessibilityLabel(L("\(more.count) more in the menu of this row", "\(more.count) weitere im Menü dieser Zeile"))
                        }
                    }
                }
                .contextMenu {
                    if let u { Button { Clip.copy(u.absoluteString) } label: { Label(L("Copy URL", "URL kopieren"), systemImage: "doc.on.doc") } }
                    Button { Clip.copy(d) } label: { Label(L("Copy the name", "Namen kopieren"), systemImage: "textformat") }
                    ForEach(more, id: \.self) { m in
                        if let u = DetailStatus.domainURL(m) { Link(destination: u) { Label(m, systemImage: "globe") } }
                    }
                }
                if !store.ignoreLink, ManagedConfig.current.costs(user: true), let cost = (store.demo ? DemoData.feed() : store.feed)
                    .flatMap({ CostLogic.projectMonth($0, platform: p.provider.rawValue, name: p.name) }) {
                    Label(cost, systemImage: "creditcard").font(.callout)
                }
                if !store.ignoreLink, let note = (store.demo ? DemoData.feed() : store.feed).flatMap({ FeedWords.domainNote($0, domains: [d] + more) }) {
                    Label(note, systemImage: "exclamationmark.shield").font(.footnote).foregroundStyle(.secondary)
                }
                if !store.ignoreLink, let note = (store.demo ? DemoData.feed() : store.feed).flatMap({ FeedWords.dnsNote($0, domains: [d] + more) }) {
                    Label(note, systemImage: "network.slash").font(.footnote).foregroundStyle(.secondary)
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
            // The number up here, the commits themselves further down.
            if p.changed, let n = p.pendingCommits, n > 0 {
                let row = LabeledContent(L("Waiting commits", "Wartende Commits"), value: "\(n)" + (p.pendingCapped ? "+" : ""))
                if let showPending, p.pendingTitles?.isEmpty == false {
                    Button(action: showPending) { row.foregroundStyle(Color.primary) }
                        .accessibilityHint(L("Shows the waiting commits", "Zeigt die wartenden Commits"))
                } else { row }
            }
            // One clock for the times, so they move together.
            // Not from a history older than the newest attempt: it would name the build before.
            let stale = p.latestAt.map { at in !records.contains { ($0.at ?? .distantPast) >= at.addingTimeInterval(-1) } } ?? false
            let finished = p.building || p.failed || stale ? nil : DetailCommits.lastFinished(records)
            if (p.oldestPendingAt != nil && p.changed) || p.liveAt != nil || ((p.building || p.failed) && p.latestAt != nil) || finished != nil {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    if let d = p.oldestPendingAt, p.changed {
                        timeRow(L("Waiting since", "Wartet seit"), d, now: ctx.date)
                            .foregroundStyle(PendingAge.level(d, now: ctx.date) == .stale ? Color.warningText : .primary)
                    }
                    if let d = p.liveAt { timeRow(L("Live for", "Live seit"), d, now: ctx.date) }
                    if p.building || p.failed, let d = p.latestAt { timeRow(L("Last build began", "Letzter Build begann"), d, now: ctx.date) }
                    // Since the first failure no good deploy followed, from the history read before.
                    if p.failed, let d = PhoneHealth.outages([p], history: { _ in records }, now: ctx.date).first?.since {
                        timeRow(L("Failing for", "Fehlerhaft seit"), d, now: ctx.date)
                    }
                    // After a build that went through: when it ended and how long it took (B480).
                    if let f = finished {
                        let ago = ctx.date.timeIntervalSince(f.at) < 60 ? L("just now", "gerade eben") : L("\(DetailStatus.span(ctx.date.timeIntervalSince(f.at))) ago", "vor \(DetailStatus.span(ctx.date.timeIntervalSince(f.at)))")
                        LabeledContent(L("Last build finished", "Letzter Build fertig")) { Text(ago + " · " + L("took \(DeployStats.duration(f.took))", "dauerte \(DeployStats.duration(f.took))")) }
                            .contextMenu { Text(f.at.formatted(date: .abbreviated, time: .shortened)) }
                    }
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
            // Who started the deploy that is live, when the host says so (from the history read here).
            if !NameMask.on, let by = HistoryCache.load(p.key)?.first(where: { $0.current })?.creator {
                LabeledContent(L("Last deployed by", "Zuletzt deployt von"), value: PrivacyMode.shownAuthor(by))
            }
            // Hide and mute for a while, as in the list (B484): it leaves the waiting list, widgets and notes until then.
            Menu {
                ForEach(SnoozeLength.available(), id: \.self) { l in
                    Button(l.title) { Snooze.hide(p.key, for: l); hiddenUntil = Snooze.active()[p.key] }
                }
                if hiddenUntil != nil {
                    Button(L("Show again", "Wieder zeigen")) { Snooze.show(p.key); hiddenUntil = nil }
                }
            } label: {
                LabeledContent(L("Hide and mute", "Ausblenden und stumm")) {
                    // Not today: with weekday and date, or a week's hiding reads like a few hours.
                    Text(hiddenUntil.map { end in
                        let time = Date.FormatStyle(date: .omitted, time: .shortened)
                        let when = end.formatted((Calendar.current.isDateInToday(end) ? time : time.weekday(.abbreviated).day().month()).locale(appLocale))
                        return L("until \(when)", "bis \(when)")
                    } ?? L("off", "aus"))
                }
            }
            .sensoryFeedback(.selection, trigger: hiddenUntil)
            // The Mac's rating of what waits (iPhone link); the phone cannot work it out itself.
            if p.changed, !store.demo, !store.ignoreLink, let s = store.autopilot,
               let rated = DetailStatus.risk(risks: s.autopilot.risks, key: DetailStatus.riskKey(provider: p.provider, name: p.name, id: p.id), noteAt: s.at, staleAfter: AutopilotCard.staleAfter) {
                let high = rated.level == "red"
                let risk = Label(L("From your Mac: ", "Vom Mac: ") + (high ? L("Risk: high", "Risiko: hoch") : L("Risk: medium", "Risiko: mittel")) + (rated.reason.map { " · " + $0 } ?? ""),
                                 systemImage: high ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(high ? Color.errorText : Color.warningText)
                // A tap shows the commits the rating is about (B488).
                if let showPending {
                    Button(action: showPending) { risk }
                        .accessibilityHint(L("Shows the waiting commits", "Zeigt die wartenden Commits"))
                } else { risk }
            }
            if let e = p.fetchError {
                Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.errorText).textSelection(.enabled)
                // The same help as under a failed build's log (B490).
                ErrorHelpLink(message: e)
                if p.githubKeyRejected == true {
                    Button(L("Set the GitHub token …", "GitHub-Token einrichten …")) { store.openPage = AppPage.keys }.font(.footnote)
                }
                Button(L("Try again", "Erneut versuchen")) { Task { await store.refreshByHand() } }.font(.footnote)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if p.autoDeploy && p.provider == .vercel {
                    // The command as code, not with its backticks (B491), and one tap copies it for the Mac (B493).
                    Text(markdown(L("To turn it off for Vercel use the Mac app or `\(Self.vercelOff)`: it disconnects Git and remembers the repository.",
                                    "Bei Vercel schaltest du es in der Mac-App oder mit `\(Self.vercelOff)` ab: Das trennt Git und merkt sich das Repository.")))
                        .contextMenu { Button { Clip.copy(Self.vercelOff) } label: { Label(L("Copy command", "Befehl kopieren"), systemImage: "doc.on.doc") } }
                    Button { Clip.copy(Self.vercelOff) } label: { Label(L("Copy command", "Befehl kopieren"), systemImage: "doc.on.doc") }
                        .font(.footnote)
                }
                if p.autoDeploy && p.provider == .render {
                    Text(DetailCommits.renderAutoText(branch: p.branch, minutes: DetailCommits.buildMinutes(records, since: DetailCommits.monthStart())))
                }
                if p.openPRsCapped { Text(L("GitHub counts up to 100 open pull requests here.", "GitHub zählt hier bis zu 100 offene Pull Requests.")) }
            }
        }
        .labeledContentStyle(StackedWhenLarge())
    }

    /// The rollout with its two buttons. Each asks first, then Face ID (PhoneStore.advanceRolling, abortRolling).
    @ViewBuilder private func rollingRows(_ r: Vercel.RollingRelease, _ p: PhoneProject) -> some View {
        Label(r.text, systemImage: "chart.pie").foregroundStyle(Color.warningText)
        if r.canaryId != nil, r.nextStage != nil {
            let title = r.nextPercent.map { L("Advance to \($0) % …", "Auf \($0) % weiterschalten …") } ?? L("Advance the rollout …", "Rollout weiterschalten …")
            Button(title) { askAdvance = r }
                .disabled(store.running[p.key] != nil)
                .confirmationDialog(L("Advance the rollout of \(p.shownName)?", "Rollout von \(p.shownName) weiterschalten?"),
                                    isPresented: Binding(get: { askAdvance != nil }, set: { if !$0 { askAdvance = nil } }),
                                    titleVisibility: .visible, presenting: askAdvance) { seen in
                    Button(L("Advance", "Weiterschalten")) {
                        Task { await store.advanceRolling(p, seen); rolling = await store.rollingRelease(p) }
                    }
                } message: { _ in
                    Text(L("More visitors get the new deploy. Asks for Face ID.", "Mehr Besucher bekommen den neuen Deploy. Fragt nach Face ID."))
                }
        }
        if r.canaryId != nil, r.liveId != nil {
            Button(L("Abort the rollout …", "Rollout abbrechen …"), role: .destructive) { askAbort = r }
                .disabled(store.running[p.key] != nil)
                .confirmationDialog(L("Abort the rollout of \(p.shownName)?", "Rollout von \(p.shownName) abbrechen?"),
                                    isPresented: Binding(get: { askAbort != nil }, set: { if !$0 { askAbort = nil } }),
                                    titleVisibility: .visible, presenting: askAbort) { seen in
                    Button(L("Abort the rollout", "Rollout abbrechen"), role: .destructive) {
                        Task { await store.abortRolling(p, seen); rolling = await store.rollingRelease(p) }
                    }
                } message: { _ in
                    Text(L("This is a rollback: all visitors get the deploy before, and Vercel keeps it until you promote a newer one in the dashboard. Asks for Face ID.",
                           "Das ist ein Rollback: Alle Besucher bekommen den Deploy davor, und Vercel behält ihn, bis du im Dashboard einen neueren beförderst. Fragt nach Face ID."))
                }
        }
    }

    static let vercelOff = "deploys vercel off"

    private func markdown(_ s: String) -> AttributedString { (try? AttributedString(markdown: s)) ?? AttributedString(s) }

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
                let start = DetailStatus.runStart(state: r, building: p.building, latestAt: p.latestAt,
                                                  followed: FollowedRuns.fresh(now: ctx.date).first { $0.key == p.key }?.started)
                let elapsed = start.map { ctx.date.timeIntervalSince($0) }
                let left = start.flatMap { DetailStatus.leftText(started: $0, records: records, typical: typical, now: ctx.date) }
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
