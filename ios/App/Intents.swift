// Deploy Center for iPhone — Siri, Shortcuts and Spotlight: read-only questions about the last state read.
// No deploy here: a deploy asks for Face ID in the app, and a voice command is no place for that.

import AppIntents
import Foundation

extension Spoken {
    /// The state the app saved last (the background refresh saves it too). Nil: nothing read yet.
    static func last() -> (projects: [PhoneProject], at: Date)? {
        if UserDefaults.standard.bool(forKey: "demo") { return (DemoData.projects(), Date()) }
        // Saved before a company rule changed: what it leaves out is not named either.
        return Background.loadLast().map { (projects: $0.projects.filter(ManagedConfig.current.lists), at: $0.at) }
    }
}

struct WaitingIntent: AppIntent {
    static let title: LocalizedStringResource = "What waits to deploy"
    static let description = IntentDescription("Waiting pull requests and failed deploys, from the state Deploy Center read last.")
    /// Project names and failures are not for a locked phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    /// The dialog for Siri, and the number of waiting PRs as a value a Shortcut can use. Nothing read yet is an error,
    /// not a value: "-1" would make "is not 0" true in an automation.
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> & ShowsSnippetView {
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        let hide = PhoneStore.hideNames
        let feed = PhoneStore.shared.ignoreLink ? nil : PhoneStore.shared.feed
        return .result(value: l.projects.waitingPRCount, dialog: IntentDialog(stringLiteral: Spoken.waiting(l.projects, at: l.at, hideNames: hide) + Spoken.feedNotes(feed, hideNames: hide)),
                       view: SiriCard(rows: Spoken.cardRows(l.projects, hideNames: hide), all: l.projects, hideNames: hide, at: l.at,
                                      more: Spoken.cardOverflowText(l.projects, hideNames: hide)))
    }
}

struct FailuresIntent: AppIntent {
    static let title: LocalizedStringResource = "Failed deploys"
    static let description = IntentDescription("Which projects failed, from the state Deploy Center read last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    /// The value is the number of failed projects ("if greater than 0, then …").
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> & ShowsSnippetView {
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        let failed = l.projects.filter(\.failed), hide = PhoneStore.hideNames
        return .result(value: failed.count, dialog: IntentDialog(stringLiteral: Spoken.failures(failed, hideNames: hide) + Spoken.cause(failed.first.flatMap { CauseMemo.get($0.key) }, hideNames: hide) + Spoken.age(l.at)),
                       view: SiriCard(rows: Spoken.cardRows(failed, hideNames: hide), all: l.projects, hideNames: hide, at: l.at))
    }
}

struct LiveTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Live today"
    static let description = IntentDescription("Which projects went live today, from the state Deploy Center read last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    /// The value is the number of projects that went live today.
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        let count = l.projects.filter { p in p.liveAt.map { Calendar.current.isDateInToday($0) } ?? false }.count
        return .result(value: count, dialog: IntentDialog(stringLiteral: Spoken.liveToday(l.projects, hideNames: PhoneStore.hideNames) + Spoken.age(l.at)))
    }
}

/// Asks GitHub, as the page "Waiting for your approval" does; approving stays a review on GitHub. Without a spoken
/// phrase of its own: iOS allows ten App Shortcuts, the action is found in the Shortcuts app.
struct MyApprovalsIntent: AppIntent {
    static let title: LocalizedStringResource = "My approvals"
    static let description = IntentDescription("The pull requests that wait for your approval, as text.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let store = PhoneStore.shared
        if store.loadedAt == nil { _ = await store.reload() }
        await store.loadApprovals()
        let s = store.inbox
        guard !s.noToken else { throw IntentRejected(text: L("No GitHub token: add one in Deploy Center.", "Kein GitHub-Token: hinterlege einen in Deploy Center.")) }
        guard s.at != nil else { throw IntentRejected(text: s.problems.first ?? L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        let text = ApprovalInbox.text(ApprovalInbox.sorted(s.entries, now: Date()), hideNames: PhoneStore.hideNames, partial: !s.problems.isEmpty)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

/// A project as Shortcuts and Siri know it: from the last state read. With "Lock the app" none is offered (the names stay behind the lock).
/// Indexed: its Spotlight hit is tied to it (`associateAppEntity`), so Siri and Apple Intelligence know which project it is.
struct ProjectEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = ProjectQuery()
    var id: String
    var name: String
    var platform: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(platform)") }
}

struct ProjectQuery: EntityQuery {
    private func all() async -> [ProjectEntity] {
        await MainActor.run {
            guard !PhoneStore.hideNames, let l = Spoken.last() else { return [] }
            return l.projects.map { ProjectEntity(id: $0.key, name: $0.name, platform: $0.provider.rawValue) }
        }
    }
    func entities(for identifiers: [String]) async throws -> [ProjectEntity] { await all().filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [ProjectEntity] { await all() }
}

extension ProjectEntity {
    init(_ p: PhoneProject) { self.init(id: p.key, name: p.name, platform: p.provider.rawValue) }

    /// The failed or waiting projects of the last state read. An error, not an empty list, where the list cannot be
    /// given: an automation would read "empty" as "all is well".
    @MainActor static func list(failed: Bool) throws -> [ProjectEntity] {
        guard !PhoneStore.hideNames else {
            throw IntentRejected(text: L("The project names are hidden: the count actions still answer.", "Die Projektnamen sind verborgen: Die Zähl-Aktionen antworten weiterhin."))
        }
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        return Spoken.listed(l.projects, failed: failed).map { ProjectEntity($0) }
    }
}

/// The values behind "Failed deploys" and "What waits to deploy": the projects themselves ("repeat with each").
/// Actions of their own, so the number those two return stays what existing shortcuts expect.
struct FailedProjectsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get failed projects"
    static let description = IntentDescription("The projects whose last deploy failed, as a list, from the state Deploy Center read last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[ProjectEntity]> {
        .result(value: try ProjectEntity.list(failed: true))
    }
}

struct WaitingProjectsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get waiting projects"
    static let description = IntentDescription("The projects with changes that wait to go live, as a list, from the state Deploy Center read last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[ProjectEntity]> {
        .result(value: try ProjectEntity.list(failed: false))
    }
}

/// Opens a project in the app. Shows it; starts nothing.
struct OpenProjectIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open a project"
    static let description = IntentDescription("Shows a project in Deploy Center.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Project") var target: ProjectEntity

    @MainActor func perform() async throws -> some IntentResult {
        PhoneStore.shared.openKey = target.id
        return .result()
    }
}

/// An intent that says no, with a sentence Siri and Shortcuts show.
struct IntentRejected: Error, CustomLocalizedStringResourceConvertible {
    let text: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(String.LocalizationValue(text)) }
}

/// Opens the question "Deploy this project?" in the app. Nothing starts: the question still needs a tap and Face ID, Touch ID or the code.
struct PrepareDeployIntent: AppIntent {
    static let title: LocalizedStringResource = "Prepare a deploy"
    static let description = IntentDescription("Opens the confirmation for a deploy. Nothing starts until you confirm it with Face ID.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Project") var project: ProjectEntity

    @MainActor func perform() async throws -> some IntentResult {
        // A project this app cannot deploy (a GitLab source, paused): said, not a silent "done".
        if let p = Spoken.last()?.projects.first(where: { $0.key == project.id }), !p.deployable {
            throw IntentRejected(text: L("\(p.shownName) cannot be deployed from this app.", "\(p.shownName) kann von dieser App nicht deployt werden."))
        }
        // Why the rules refuse it, as the shortcut's error (only what no break-glass lifts; the rest the question says).
        if let p = PhoneStore.shared.projects.first(where: { $0.key == project.id }), let why = PhoneStore.shared.localRefusal(p) {
            throw IntentRejected(text: why)
        }
        PhoneStore.shared.confirmDeployKey = project.id
        return .result()
    }
}

struct DeployCenterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WaitingIntent(), phrases: ["What waits in \(.applicationName)", "What is waiting in \(.applicationName)", "What waits at \(.applicationName)", "Is anything waiting in \(.applicationName)"],
                    shortTitle: "What waits", systemImageName: "clock")
        AppShortcut(intent: FailuresIntent(), phrases: ["Failed deploys in \(.applicationName)", "What failed in \(.applicationName)", "Did a deploy fail in \(.applicationName)"],
                    shortTitle: "Failed deploys", systemImageName: "exclamationmark.triangle")
        AppShortcut(intent: LiveTodayIntent(), phrases: ["What went live today in \(.applicationName)", "Live today in \(.applicationName)", "What shipped today in \(.applicationName)"],
                    shortTitle: "Live today", systemImageName: "checkmark.circle")
        AppShortcut(intent: RefreshAndAskIntent(), phrases: ["Check \(.applicationName) now", "Refresh \(.applicationName)"],
                    shortTitle: "Read now", systemImageName: "arrow.clockwise")
        AppShortcut(intent: IsLiveIntent(), phrases: ["Is \(\.$project) live in \(.applicationName)"],
                    shortTitle: "Is it live?", systemImageName: "dot.radiowaves.left.and.right")
        AppShortcut(intent: MacStatusIntent(), phrases: ["How is the computer in \(.applicationName)", "How is my computer in \(.applicationName)"],
                    shortTitle: "How is the Mac", systemImageName: "desktopcomputer")
        AppShortcut(intent: StopAllSessionsIntent(), phrases: ["Stop all sessions in \(.applicationName)"],
                    shortTitle: "Stop all sessions", systemImageName: "stop.circle")
        AppShortcut(intent: LockMacIntent(), phrases: ["Lock the computer with \(.applicationName)"],
                    shortTitle: "Lock the Mac", systemImageName: "lock")
        // With a project: "Open Atlas in Deploy Center" (also in Spotlight and the Shortcuts gallery). Nothing starts by itself.
        AppShortcut(intent: OpenProjectIntent(), phrases: ["Open \(\.$target) in \(.applicationName)", "Show \(\.$target) in \(.applicationName)"],
                    shortTitle: "Open a project", systemImageName: "folder")
        // Only opens the confirmation: the deploy itself still needs a tap and Face ID.
        AppShortcut(intent: PrepareDeployIntent(), phrases: ["Prepare a deploy of \(\.$project) in \(.applicationName)", "Deploy \(\.$project) with \(.applicationName)"],
                    shortTitle: "Prepare a deploy", systemImageName: "paperplane")
    }
}

/// "I am on call" for one shift (12 hours), as the switch in Settings: production failures then come through mutes,
/// quiet hours and Focus. Only this iPhone's notifications change; no server, nothing is deployed.
struct TakeOnCallIntent: AppIntent {
    static let title: LocalizedStringResource = "Take over on call"
    static let description = IntentDescription("For 12 hours, production failures come through mutes, quiet hours and Focus on this device.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let shiftHours = 12.0

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let end = Date().addingTimeInterval(Self.shiftHours * 3600)
        OnCallMode.set(until: end)
        let t = end.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        return .result(dialog: "\(L("You are on call until \(t).", "Du hast Bereitschaft bis \(t)."))")
    }
}

// MARK: - Spotlight and Handoff

import CoreSpotlight

enum Spotlight {
    /// The activity of an open project: continues on another iPhone or iPad of the same person.
    static let activity = "app.deploycenter.project"
    /// The activity of an open deploy question: the other device opens the same question (a tap and Face ID still start it).
    static let deployActivity = "app.deploycenter.deploy"
    /// nil: not written in this launch yet (an earlier launch may have left items behind).
    private static var indexed: [String]? = nil
    private static var indexedIDs: Set<String> = []
    /// The person's "Keep projects out of Spotlight" or the MDM's allowSpotlight.
    static var keptOut: Bool { !ManagedConfig.current.spotlight(user: !UserDefaults.standard.bool(forKey: "noSpotlight")) }

    /// Project names in Spotlight, opening the project. Demo projects are not indexed, and neither is anything when
    /// "Keep out of Spotlight" is on (the domain would sit in the system-wide index); only when the list changed.
    /// The new items are written first and only the ones that are gone are removed: no gap where a project is missing.
    @MainActor static func index(_ all: [PhoneProject], demo: Bool) {
        // A hidden project is not offered by the system search either; it is removed below.
        let hidden = Set(Snooze.active().keys)
        let projects = all.filter { !hidden.contains($0.key) }
        // No key (or "Remove all keys"): nothing of the account may stay in the system-wide index.
        let off = demo || projects.isEmpty || keptOut || PhoneStore.hideNames
        let labels = Tenants.labels(), sensitive = Tenants.sensitive()
        func label(_ p: PhoneProject) -> String? { Tenants.spotlightLabel(key: p.key, labels: labels, sensitive: sensitive) }
        let keys = off ? [] : projects.map { $0.key + "|" + $0.name + "|" + ($0.domain ?? "") + "|" + $0.stateText + "|" + (label($0) ?? "") }
        guard keys != indexed else { return }
        let firstOfLaunch = indexed == nil
        indexed = keys
        let idx = CSSearchableIndex.default()
        let now = off ? Set<String>() : Set(projects.map(\.key))
        let gone = Array(indexedIDs.subtracting(now).union(hidden))
        indexedIDs = now
        if PhoneStore.hideNames || keptOut { Donations.forgetProjects() }
        if off {
            // Also what an earlier launch left behind: the index outlives the process.
            idx.deleteAllSearchableItems { _ in }
            return
        }
        let items = projects.map { p in
            let a = CSSearchableItemAttributeSet(contentType: .text)
            a.title = p.name
            let client = label(p)
            a.contentDescription = (client.map { $0 + " · " } ?? "") + p.stateText + " · " + p.provider.rawValue + (p.domain.map { " · " + $0 } ?? "")
            // Found by "deploy", "vercel" or the like too, not only by the name (IDEEN-12 C36).
            a.keywords = ["deploy", p.provider.rawValue, "Deploy Center"] + [client, p.repo, p.domain, p.branch].compactMap { $0 }
            let item = CSSearchableItem(uniqueIdentifier: p.key, domainIdentifier: "projects", attributeSet: a)
            item.expirationDate = .distantFuture   // the default is a month: a project stays findable
            item.associateAppEntity(ProjectEntity(id: p.key, name: p.name, platform: p.provider.rawValue), priority: 1)
            return item
        }
        // After a start nothing knows what an earlier run left (deleted or renamed projects): the domain is cleared
        // first. The index runs its operations in the order they are asked for.
        if firstOfLaunch { idx.deleteSearchableItems(withDomainIdentifiers: ["projects"]) { _ in } }
        idx.indexSearchableItems(items) { error in
            // Not written: an old client label may still be searchable, so the next call clears the domain and writes again.
            if error != nil { Task { @MainActor in indexed = nil } }
            if !gone.isEmpty { idx.deleteSearchableItems(withIdentifiers: gone) { _ in } }
        }
    }

    /// The project key of a Spotlight hit or a handed-off activity.
    static func key(_ a: NSUserActivity) -> String? {
        if a.activityType == CSSearchableItemActionType { return a.userInfo?[CSSearchableItemActivityIdentifier] as? String }
        return a.userInfo?["project"] as? String
    }
}

/// The state as JSON for a company's automations (IDEEN-74 P 1089): docs/status-export.schema.json, version 1.
/// From the state read last; nothing is fetched and nothing is started. With hidden names the names are left out.
struct StatusJSONIntent: AppIntent {
    static let title: LocalizedStringResource = "Deploy status as JSON"
    static let description = IntentDescription("The projects, failures and waiting changes as JSON text for an automation, from the state Deploy Center read last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let l = Spoken.last() else { throw IntentRejected(text: L("Nothing read yet: open Deploy Center once.", "Noch nichts gelesen: öffne Deploy Center einmal.")) }
        let open = Dictionary(IncidentStore.open().map { ($0.project, $0.startedAt) }, uniquingKeysWith: { a, b in min(a, b) })
        let rows = l.projects.map { p in
            StatusExport.Row(name: p.name, platform: p.provider.rawValue, state: p.latestState ?? p.liveState ?? "", failed: p.failed,
                             waitingCommits: p.pendingCommits ?? 0, waitingPRs: p.pendingPRs ?? 0, liveAt: p.liveAt, incidentSince: open[p.key])
        }
        let doc = StatusExport.make(rows, readAt: l.at, demo: UserDefaults.standard.bool(forKey: "demo"), hideNames: PhoneStore.hideNames)
        return .result(value: StatusExport.json(doc))
    }
}
