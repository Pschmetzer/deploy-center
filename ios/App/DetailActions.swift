// The actions of a project's detail and the questions before them. Each one asks first, then Face ID (PhoneStore).

import SwiftUI

/// Deploy, follow, cancel, roll back and, on Render, the service and auto-deploy.
struct DetailActionSection: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let project: PhoneProject
    @Binding var confirmCancel: Bool
    @Binding var renderAction: RenderAction?
    @State private var showHow = false
    /// Counts taps on "Follow the build", for their haptic.
    @State private var followTaps = 0

    /// Where VoiceOver's "Actions" rotor jumps to.
    static let deployRow = "action.deploy", cancelRow = "action.cancel", rollbackRow = "action.rollback"

    /// A build of this project runs and can be stopped from here.
    /// The organization's freeze or the Mac's closed time that holds now, in one sentence; nil when open or unknown.
    static func freezeNote(_ feed: PhoneFeed?, now: Date = Date()) -> String? {
        var mac: Date?
        if let f = feed, f.closed(at: now) == true { mac = f.freeze?.changesAt.flatMap { ISO8601DateFormatter().date(from: $0) } ?? .distantFuture }
        return Freeze.active(Freeze.timeline(mdm: ManagedConfig.current.freezeCalendar ?? [], team: [], macUntil: mac, now: now).spans, now: now)
            .map { Freeze.banner($0, now: now) }
    }

    static func canCancel(_ p: PhoneProject, _ store: PhoneStore) -> Bool {
        Roles.current().may(.cancel) && DetailStatus.canCancel(buildId: store.buildId(p), building: p.building, running: store.running[p.key])
    }

    var body: some View {
        let p = project
        let busy = store.running[p.key] != nil
        // Known once it was looked up; not shown any more after something else went live.
        let target = asks.found[p.key].flatMap { $0.live == p.liveId ? DetailStatus.rollbackLabel($0.target) : nil }
        let deployOff = p.deployBlocked(running: busy, offline: store.offline)
        // An observer gets no buttons at all, only why.
        let observer = Roles.current().role == .viewer
        if observer {
            Section {
                Label(Roles.header(Roles.current()), systemImage: "eye")
            } footer: {
                Text(L("Look only: no deploy, rollback or cancel from this iPhone.", "Nur ansehen: Von diesem iPhone kein Deploy, Zurückrollen oder Abbrechen."))
            }
        } else {
        Section {
            // A closed time is said above the button, not only in the question.
            if let freeze = store.ignoreLink ? nil : Self.freezeNote(store.feed) {
                Label(freeze, systemImage: "snowflake").font(.footnote).foregroundStyle(Color.errorText)
            }
            // Deploy and roll back keep their place, whatever else the project offers.
            Button {
                asks.deploy = p
            } label: {
                HStack {
                    if busy { ProgressView() } else { Image(systemName: "paperplane") }
                    Text(DetailStatus.deployTitle(sha: p.headSha, failed: p.failed, changed: !p.upToDate))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!asks.canDeploy(p, store))
            .accessibilityHint(deployOff ?? store.gateLocks[p.key]?.lines.joined(separator: " ") ?? "")
            .sensoryFeedback(trigger: followTaps) { _, _ -> SensoryFeedback? in Haptics.on ? .success : nil }
            .id(Self.deployRow)
            Button {
                asks.askRollback(p, store)
            } label: {
                HStack {
                    Label(target.map { L("Roll back to \($0) …", "Zurückrollen auf \($0) …") } ?? L("Roll back …", "Zurückrollen …"), systemImage: "arrow.uturn.backward")
                    if asks.finding == p.key {
                        Spacer()
                        ProgressView().accessibilityLabel(L("Finding the deploy to go back to", "Suche den Deploy zum Zurückrollen"))
                    }
                }
            }
            .disabled(!asks.canRollBack(p, store))
            .id(Self.rollbackRow)
        } footer: {
            let how = store.unlockName
            VStack(alignment: .leading, spacing: 4) {
                if let why = deployOff {
                    ReasonText(text: L("Deploy is off: ", "Deploy ist aus: ") + why)
                } else if let lock = store.gateLocks[p.key] {
                    // The button stays: its question asks the gate again and names the same reasons.
                    ReasonText(text: ([L("Deploy is locked:", "Deploy ist gesperrt:")] + lock.lines).joined(separator: "\n"))
                    // The rules in force and the file they come from.
                    // Approvals are given on GitHub: this only opens the pull request of the commit, it writes nothing.
                    if lock.lock != nil, let repo = p.repo, let sha = lock.sha ?? p.headSha, let url = URL(string: "https://github.com/\(repo)/pulls?q=is%3Apr+\(sha)") {
                        Link(L("Request approval (open the pull request)", "Freigabe anfragen (Pull Request öffnen)"), destination: url)
                    }
                    NavigationLink(L("Why locked?", "Warum gesperrt?")) { PolicyView(store: store, start: p.key) }
                } else if p.deployable {
                    NavigationLink(L("Rules in force", "Geltende Regeln")) { PolicyView(store: store, start: p.key) }
                }
                // Who has approved the commit and how long that still counts, from the last check.
                if let note = store.gateChecks[p.key]?.note { Text(note) }
                // Offline is said once, above; an open question is no reason to name.
                if !store.offline && !asks.busy, !asks.canRollBack(p, store), let why = asks.rollbackBlocked(p, store) {
                    ReasonText(text: L("Roll back is off: ", "Zurückrollen ist aus: ") + why)
                }
                TermHelp(term: .rollback)
                Button { showHow = true } label: { Label(L("How it is confirmed", "So wird bestätigt"), systemImage: "info.circle") }
                    .buttonStyle(.borderless)
                    .popover(isPresented: $showHow) {
                        Text(L("Each deploy, cancel, rollback and service change asks for \(how). It goes straight from this device to \(p.provider.rawValue).",
                               "Jeder Deploy, Abbruch, jedes Zurückrollen und jede Dienständerung fragt nach \(how). Es geht direkt von diesem Gerät an \(p.provider.rawValue)."))
                            .font(.callout).fixedSize(horizontal: false, vertical: true).padding().frame(idealWidth: 300).presentationCompactAdaptation(.popover)
                    }
                if let b = store.biometryNotSetUp {
                    Text(L("Set up \(b) in Settings for faster confirmation.", "Richte \(b) in den Einstellungen ein, um schneller zu bestätigen."))
                }
            }
        }
        }
        // Pausing and restarting touch what is live: apart from Deploy, so a slip does not hit them.
        if p.provider == .render && !observer {
            Section {
                ForEach(p.paused ? [RenderAction.resume] : [.restart, .suspend], id: \.self) { a in
                    Button(role: a == .suspend ? .destructive : nil) { renderAction = a } label: { Label(a.title, systemImage: a.icon) }
                        .disabled(busy || p.building || store.offline)
                }
            } header: { Text(L("Service", "Dienst")) } footer: {
                if busy || p.building { Text(L("Service actions are off while a build runs.", "Dienst-Aktionen sind aus, solange ein Build läuft.")) }
                else if store.offline { Text(L("Service actions are off while offline.", "Dienst-Aktionen sind offline aus.")) }
            }
        }
        // A build that a push started: watch it here for the end note and the Live Activity.
        let follow = p.building && store.running[p.key] == nil && p.latestId != nil && !store.offline
        let following = p.building && DetailStatus.isDeployRun(store.running[p.key])
        if follow || following || Self.canCancel(p, store) {
            Section {
                if follow {
                    Button { followTaps += 1; Task { await store.followBuild(p) } } label: { Label(L("Follow the build", "Build verfolgen"), systemImage: "eye") }
                }
                if following { Label(L("Following", "Wird verfolgt"), systemImage: "checkmark").foregroundStyle(.secondary) }
                if Self.canCancel(p, store) {
                    Button(role: .destructive) { Haptics.warning(); confirmCancel = true } label: {
                        Label(L("Cancel the build …", "Build abbrechen …"), systemImage: "stop.circle")
                    }
                    .disabled(store.offline)
                    .id(Self.cancelRow)
                }
            }
        }
    }
}

/// The title of the detail: the name (cut in the middle when long), platform and state below it, and a menu on a tap.
struct DetailTitle: View {
    let project: PhoneProject
    let demo: Bool

    var body: some View {
        let p = project
        // From the histories this iPhone has read; no history, no grade.
        let score = HistoryCache.load(p.key).flatMap { PhoneHealth.score($0).score }
        let grade = score.map { HealthGrade.letter($0) }
        Menu {
            if let score, let grade {
                Section(L("Health grade \(grade) (\(score)/100)", "Gesundheitsnote \(grade) (\(score)/100)")) {
                    Text(L("From failed deploys, build times and how long a failure stays open. ", "Aus fehlgeschlagenen Deploys, Build-Dauer und wie lange ein Fehler offen bleibt. ") + HealthGrade.scale)
                }
            }
            Button { Clip.copy(p.shownName) } label: { Label(L("Copy name", "Namen kopieren"), systemImage: "doc.on.doc") }
            if !demo, let u = p.dashboardURL { Link(destination: u) { Label(L("Open dashboard", "Dashboard öffnen"), systemImage: "arrow.up.right.square") } }
            ShareLink(item: p.statusLine) { Label(L("Share status", "Status teilen"), systemImage: "square.and.arrow.up") }.managedShare()
        } label: {
            VStack(spacing: 0) {
                Text(p.shownName).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(p.provider.rawValue + " · " + p.stateText + (grade.map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .foregroundStyle(Color.primary)
        }
        .accessibilityLabel(p.shownName + ", " + p.provider.rawValue + ", " + p.stateText + (grade.map { ", " + L("health grade ", "Gesundheitsnote ") + $0 } ?? ""))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The questions before a service change, an auto-deploy change and a cancel.
struct DetailDialogs: ViewModifier {
    let store: PhoneStore
    let project: PhoneProject
    @Binding var confirmCancel: Bool
    @Binding var renderAction: RenderAction?
    @Binding var confirmAuto: Bool

    func body(content: Content) -> some View {
        let p = project
        content
            .confirmationDialog(renderAction?.confirmTitle(p.shownName) ?? "",
                                isPresented: Binding(get: { renderAction != nil }, set: { if !$0 { renderAction = nil } }), titleVisibility: .visible) {
                Button(renderAction?.verb ?? "", role: renderAction == .suspend ? .destructive : nil) {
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
                Button(p.autoDeploy ? L("Turn off", "Abschalten") : L("Turn on (every push builds)", "Einschalten (jeder Push baut)")) { Task { await store.setAutoDeploy(p, on: !p.autoDeploy) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(p.autoDeploy ? L("Pushes no longer build; you deploy by hand. This is the setting that saves build minutes.", "Pushes bauen nicht mehr; du deployst von Hand. So sparst du Build-Minuten.")
                     : L("Every push builds and goes live again (Render: On Commit).", "Jeder Push baut wieder und geht live (Render: On Commit)."))
            }
            .confirmationDialog(L("Cancel the build of \(p.shownName)?", "Build von \(p.shownName) abbrechen?"), isPresented: $confirmCancel, titleVisibility: .visible) {
                Button(L("Cancel the build", "Build abbrechen"), role: .destructive) { Task { await store.cancelBuild(p) } }
                Button(L("Keep building", "Weiterbauen"), role: .cancel) {}
            } message: {
                let ran = p.building ? p.latestAt.map { HistoryRows.runningFor(since: $0) + " · " } ?? "" : ""
                Text(ran + L("What is live stays live. Build minutes used so far still count.", "Was live ist, bleibt live. Bisher verbrauchte Build-Minuten zählen trotzdem."))
            }
    }
}
