// Deploy Center for iPhone — More for Siri and Shortcuts: read now and answer, "is it live?", the card under an
// answer and the donations behind Siri's suggestions. Reads only; nothing here starts a deploy.

import AppIntents
import SwiftUI

/// The card Siri and Shortcuts show under an answer: the projects that need a look. With hidden names only the counts;
/// with nothing to look at a line that says so, never an empty card.
struct SiriCard: View {
    let rows: [PhoneProject]
    /// Every project of the answer: for the counts and to tell two projects of the same name apart.
    var all: [PhoneProject] = []
    var hideNames = false
    /// When the state was read: the card's footer, so an old answer shows as old.
    var at: Date?
    /// "and 4 more" under the rows.
    var more: String?
    /// Hosts without rows that were not read: then the card never says that everything is live.
    var unread: Set<ProviderKind> = []
    @Environment(\.textScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if rows.isEmpty && (!all.isEmpty || hideNames || !unread.isEmpty) {
                let failed = all.filter(\.failed).count, waiting = all.waitingOnly.count
                if failed + waiting == 0, let note = all.unreadNote(unread) {
                    Label(note, systemImage: "questionmark.circle").font(.subheadline.weight(.semibold))
                } else if failed + waiting == 0 {
                    Label(L("Everything is live", "Alles live"), systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                } else {
                    Text(L("\(failed) failed · \(waiting) waiting", "\(failed) Fehler · \(waiting) wartend")).font(.subheadline.weight(.semibold))
                }
            }
            ForEach(rows) { p in
                Group {
                    if scale.isAccessibility {
                        VStack(alignment: .leading, spacing: 2) { name(p); state(p) }
                    } else {
                        // Name and state side by side while both fit, else under each other: never "…" for both.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { name(p); Spacer(minLength: 8); state(p) }
                            VStack(alignment: .leading, spacing: 2) { name(p); state(p) }
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let more { Text(more).font(.footnote).foregroundStyle(.secondary) }
            if let at {
                Text(L("As of \(at.formatted(.dateTime.hour().minute().locale(appLocale)))", "Stand \(at.formatted(.dateTime.hour().minute().locale(appLocale)))"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private func name(_ p: PhoneProject) -> some View {
        HStack(spacing: 8) {
            Image(systemName: p.icon).foregroundStyle(p.tint).accessibilityHidden(true)
            // "shop-web-…-staging" stays told apart from "shop-web-…-production".
            Text(hideNames ? L("The project", "Das Projekt") : p.shownName).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            if !hideNames && all.filter({ $0.shownName == p.shownName }).count > 1 {
                Text(p.provider.rawValue).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    /// Text colours checked for contrast in light and dark, on Siri's background too.
    private func state(_ p: PhoneProject) -> some View {
        Text(p.stateText).font(.footnote).lineLimit(1)
            .foregroundStyle(p.failed ? Color.errorText : p.group == .waiting ? Color.warningText : Color.secondary)
    }
}

/// For automations: reads the providers now (at most 10 seconds), then answers like "What waits".
struct RefreshAndAskIntent: AppIntent {
    static let title: LocalizedStringResource = "Check now and say what waits"
    static let description = IntentDescription("Reads your projects now, for at most 10 seconds, then says what waits and what failed. Returns the number of waiting pull requests.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let budget: Duration = .seconds(10)

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> & ShowsSnippetView {
        let store = PhoneStore.shared
        var fresh = false
        // Runs without opening the app: with strict protection no key is read, the last state answers.
        let closed = !store.demo && !Keychain.mayRead(inBackground: true)
        if !store.demo && !closed {
            store.forgetKeptTokens()
            await store.refreshLink()   // started in the background, the Mac's keys are not read yet
            // Opens the app, where connecting is one step away, instead of only saying no.
            guard store.hasAccount else {
                let text = L("Nothing is connected yet: open Deploy Center and connect an account.", "Noch nichts verbunden: öffne Deploy Center und verbinde ein Konto.")
                if #available(iOS 26.0, *) { throw needsToContinueInForegroundError(IntentDialog(stringLiteral: text)) }
                throw NSError(domain: "DeployCenter", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
            }
            let before = Background.readLast()
            fresh = await Self.read(store)
            // The read replaces the saved list, so what is new since then is noted here, as in the background check.
            if fresh, let before { await store.notifyChanges(from: before) }
        }
        let state = fresh ? (projects: store.projects, at: Date(), unread: store.stale.subtracting(store.projects.map(\.provider))) : Spoken.last()
        if state == nil && closed {
            throw IntentRejected(text: L("Strict protection of the keys is on: open Deploy Center to read your projects.", "Der strenge Schutz der Schlüssel ist an: Öffne Deploy Center, um deine Projekte zu lesen."))
        }
        guard let state else { throw IntentRejected(text: L("Could not read your projects just now. Check the connection and try again.", "Die Projekte ließen sich gerade nicht lesen. Prüfe die Verbindung und versuch es noch einmal.")) }
        let hide = PhoneStore.hideNames
        var text = Spoken.waiting(state.projects, at: state.at, hideNames: hide, unread: state.unread)
        if closed {
            text += L(" Strict protection is on, so nothing was read now.", " Der strenge Schutz ist an, daher wurde jetzt nichts gelesen.")
        } else if !store.demo && (!fresh || !store.stale.isEmpty) {
            // Which host did not answer helps to place it; without one (the time ran out) the general sentence.
            // A host already named as "could not be read" is not named twice.
            let slow = ProviderKind.allCases.filter { store.stale.contains($0) && !state.unread.contains($0) }.map(\.rawValue)
            text += slow.isEmpty ? (state.unread.isEmpty ? L(" Could not read everything just now.", " Gerade ließ sich nicht alles lesen.") : "")
                : slow.count == 1 ? L(" \(slow[0]) did not answer.", " \(slow[0]) hat nicht geantwortet.")
                : L(" \(PhoneProject.nameList(slow)) did not answer.", " \(PhoneProject.nameList(slow)) haben nicht geantwortet.")
        }
        // A freeze and who is on call, from the Mac's feed.
        text += Spoken.feedNotes(store.ignoreLink ? nil : store.feed, hideNames: hide)
        return .result(value: state.projects.waitingPRCount, dialog: IntentDialog(stringLiteral: text),
                       view: SiriCard(rows: Spoken.cardRows(state.projects, hideNames: hide), all: state.projects, hideNames: hide, at: state.at,
                                      more: Spoken.cardOverflowText(state.projects, hideNames: hide), unread: state.unread))
    }

    /// False when the time ran out or a provider did not answer.
    @MainActor private static func read(_ store: PhoneStore) async -> Bool {
        await withTaskGroup(of: Bool?.self) { g in
            g.addTask { await store.reload(inBackground: true) }
            g.addTask { try? await Task.sleep(for: budget); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first ?? false
        }
    }
}

/// "Is <project> live?" with a yes or no a Shortcut can branch on.
struct IsLiveIntent: AppIntent {
    static let title: LocalizedStringResource = "Is a project live?"
    static let description = IntentDescription("Says whether the newest version of a project is live, from the state Deploy Center read last. If it is not, it says why a deploy is locked.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Project") var project: ProjectEntity

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Bool> & ShowsSnippetView {
        guard let l = Spoken.last(), let p = l.projects.first(where: { $0.key == project.id }) else {
            throw IntentRejected(text: L("Deploy Center doesn't know this project yet. Open the app to read it.", "Deploy Center kennt dieses Projekt noch nicht. Öffne die App, damit es gelesen wird."))
        }
        let hide = PhoneStore.hideNames
        let answer = Spoken.isLive(p, hideNames: hide)
        var text = answer.text
        if answer.live == false && !p.building && p.deployable { text += await Self.lockNote(p, hideNames: hide) }
        text += Spoken.age(l.at)
        // Not known counts as "no", with the dialog saying why: a Shortcut that branches on yes or no goes on instead of stopping.
        return .result(value: answer.live ?? false, dialog: IntentDialog(stringLiteral: text),
                       view: SiriCard(rows: [p], all: [p], hideNames: hide, at: l.at))
    }

    /// Why a deploy would be refused now, from the deploy gate (reads only, at most 5 seconds). Empty in the demo,
    /// with strict key protection (no key is read in the background), when nothing refuses or no answer came in time.
    @MainActor private static func lockNote(_ p: PhoneProject, hideNames: Bool) async -> String {
        let store = PhoneStore.shared
        guard !store.demo, Keychain.mayRead(inBackground: true) else { return "" }
        store.forgetKeptTokens()
        await store.refreshLink()   // started in the background, the Mac's keys are not read yet
        guard let o = await store.gateAnswer(p, until: Date().addingTimeInterval(5)), !o.allowed else { return "" }
        let now = Date()
        let spans = Freeze.timeline(mdm: ManagedConfig.current.freezeCalendar ?? [], team: o.rules?.freeze ?? [], macUntil: nil, now: now).spans
        return Spoken.locked(o.decision.reasons, freeze: Freeze.active(spans, now: now), now: now, hideNames: hideNames)
    }
}

/// What the app tells the system about your habits, so Siri can suggest it at the usual time (Lock Screen, Search).
/// It stays on the device.
@MainActor
enum Donations {
    /// The app was opened while something waits. No project is named.
    static func waiting() {
        guard !UserDefaults.standard.bool(forKey: "demo"), let l = Spoken.last(), !l.projects.waitingOnly.isEmpty else { return }
        give(WaitingIntent())
    }

    /// A deploy of this project was confirmed (not only asked). Not where names must not show outside the app.
    static func prepared(_ p: PhoneProject) {
        guard !UserDefaults.standard.bool(forKey: "demo"), !Spotlight.keptOut, !PhoneStore.hideNames else { return }
        var intent = PrepareDeployIntent()
        intent.project = ProjectEntity(id: p.key, name: p.name, platform: p.provider.rawValue)
        give(intent)
    }

    /// Names are to stay inside the app from now on: what was donated with a project goes.
    static func forgetProjects() {
        Task { _ = try? await IntentDonationManager.shared.deleteDonations(matching: .intentType(PrepareDeployIntent.self)) }
    }

    private static func give<I: AppIntent>(_ intent: I) {
        Task { _ = try? await IntentDonationManager.shared.donate(intent: intent) }
    }
}
