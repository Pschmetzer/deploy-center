// Deploy Center for iPhone — More for Siri and Shortcuts: read now and answer, "is it live?", the card under an
// answer and the donations behind Siri's suggestions. Reads only; nothing here starts a deploy.

import AppIntents
import SwiftUI

/// The card Siri and Shortcuts show under an answer: the projects that need a look.
struct SiriCard: View {
    let rows: [PhoneProject]
    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { p in
                    HStack(spacing: 8) {
                        Image(systemName: p.icon).foregroundStyle(p.tint).accessibilityHidden(true)
                        Text(p.shownName).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(p.stateText).font(.footnote).foregroundStyle(p.tint).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding()
        }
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
        if !store.demo {
            store.forgetKeptTokens()
            await store.refreshLink()   // started in the background, the Mac's keys are not read yet
            guard store.hasAccount else { throw IntentRejected(text: L("Nothing is connected yet: open Deploy Center and connect an account.", "Noch nichts verbunden: öffne Deploy Center und verbinde ein Konto.")) }
            let before = Background.readLast()
            fresh = await Self.read(store)
            // The read replaces the saved list, so what is new since then is noted here, as in the background check.
            if fresh, let before { await store.notifyChanges(from: before) }
        }
        let state = fresh ? (projects: store.projects, at: Date()) : Spoken.last()
        guard let state else { throw IntentRejected(text: L("Could not read your projects just now. Check the connection and try again.", "Die Projekte ließen sich gerade nicht lesen. Prüfe die Verbindung und versuch es noch einmal.")) }
        let hide = PhoneStore.hideNames
        var text = Spoken.waiting(state.projects, at: state.at, hideNames: hide)
        if !fresh && !store.demo { text += L(" Could not read everything just now.", " Gerade ließ sich nicht alles lesen.") }
        return .result(value: state.projects.waitingPRCount, dialog: IntentDialog(stringLiteral: text),
                       view: SiriCard(rows: Spoken.cardRows(state.projects, hideNames: hide)))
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
    static let description = IntentDescription("Says whether the newest version of a project is live, from the state Deploy Center read last. It does not read the providers now.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Project") var project: ProjectEntity

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Bool> {
        guard let l = Spoken.last(), let p = l.projects.first(where: { $0.key == project.id }) else {
            throw IntentRejected(text: L("Deploy Center doesn't know this project yet. Open the app to read it.", "Deploy Center kennt dieses Projekt noch nicht. Öffne die App, damit es gelesen wird."))
        }
        let answer = Spoken.isLive(p, hideNames: PhoneStore.hideNames)
        let text = answer.text + Spoken.age(l.at)
        guard let live = answer.live else { throw IntentRejected(text: text) }
        return .result(value: live, dialog: IntentDialog(stringLiteral: text))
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

    /// The question "Deploy this project?" opened. Not where names must not show outside the app.
    static func prepared(_ p: PhoneProject) {
        guard !UserDefaults.standard.bool(forKey: "demo"), !UserDefaults.standard.bool(forKey: "noSpotlight"), !PhoneStore.hideNames else { return }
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
