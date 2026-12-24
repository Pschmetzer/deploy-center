// Deploy Center for iPhone — The pure parts of the guided start, the demo tour, the keyboard shortcuts and
// the "Data of this app" page. Foundation only: ios/test.sh checks it.

import Foundation

/// The guided start: connect, test, widgets, notifications. Connecting happens on the welcome page,
/// the other steps in a sheet after the first connection.
enum SetupStep: Int, CaseIterable {
    case connect = 1, test, widgets, notifications
    var next: SetupStep? { SetupStep(rawValue: rawValue + 1) }
    /// The step before, for "Back"; nil on the first.
    var previous: SetupStep? { SetupStep(rawValue: rawValue - 1) }
    /// The step's name, for the heading and the step list.
    var title: String {
        switch self {
        case .connect: return L("Connect an account", "Konto verbinden")
        case .test: return L("Test the connection", "Verbindung testen")
        case .widgets: return L("Add widgets", "Widgets hinzufügen")
        case .notifications: return L("Turn on notifications", "Mitteilungen einschalten")
        }
    }
    static var count: Int { allCases.count }
    /// Set by connecting from the welcome page, cleared when the guide opens: an update never starts the guide
    /// for someone who was connected before.
    static let pendingKey = "setupPending"
    /// The guide opens once an account is there, never in the demo and never over another sheet.
    static func isDue(pending: Bool, hasAccount: Bool, demo: Bool, sheetOpen: Bool) -> Bool {
        pending && hasAccount && !demo && !sheetOpen
    }
}

/// ⌘1 to ⌘4 pick the list's filters in this order.
enum ListShortcut: Int, CaseIterable { case all = 1, waiting, building, failed, vercel, render }

/// Which haptic a confirmed action gets. A rollback feels different from a deploy.
/// `undo`: a deploy taken back in the undo window (a light tap).
enum HapticEvent { case deploy, rollback, undo }

extension ManagedConfig {
    /// allowedProviders, vercelTeamIds and renderOwnerIds: whether the phone may list a project and act on it.
    func lists(_ p: PhoneProject) -> Bool {
        guard providerAllowed(p.provider.rawValue) else { return false }
        return p.provider == .vercel ? vercelTeamReadable(p.owner) : ownerAllowed(p.owner ?? "")
    }
}

/// The MDM's allowed hosts and teams, asked before a key or an account is saved. The texts and the rules are the
/// setup link's (SetupLink.refusals); Render's workspace (renderOwnerIds) is added. An empty team is a personal
/// account: nothing to check, PolicyCheck (DC-P011) hides what the key reaches beyond the list.
enum SetupPolicy {
    static func refusals(provider: String, team: String?, managed c: ManagedConfig) -> [String] {
        let trimmed = team?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let t = trimmed.isEmpty ? nil : trimmed
        var out = SetupLink.refusals(SetupLink.Fields(providers: [provider], vercelTeam: provider == "vercel" ? t : nil,
                                                      githubOrgs: provider == "github" ? [t].compactMap { $0 } : [],
                                                      teamRepos: [], label: nil), managed: c)
        if provider == "render", let t, !c.ownerAllowed(t) {
            out.append(L("The Render workspace \(t) is not one your company allows.", "Der Render-Workspace \(t) ist keiner, den deine Firma erlaubt."))
        }
        return out
    }

    /// For keys about to be saved: the fields that changed, as (provider, new value); the Vercel team counts as
    /// "vercel". An empty value removes a key, which is never refused.
    static func refusals(saving changed: [(provider: String, value: String)], vercelTeam: String, managed c: ManagedConfig) -> [String] {
        let given = Set(changed.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { $0.provider })
        return given.sorted().flatMap { refusals(provider: $0, team: $0 == "vercel" ? vercelTeam : nil, managed: c) }
    }
}

/// Adding a further account: provider, key, role, test fetch, label. Only the state of the assistant: it never holds
/// a key and asks no host; the view does both and hands in the results. A changed provider, key or team forgets them.
struct AccountSetup: Equatable {
    enum Step: Int, CaseIterable { case provider = 1, key, role, test, label, done }

    private(set) var step = Step.provider
    private(set) var provider = ""
    private(set) var team = ""
    private(set) var hasKey = false
    private(set) var roleChecked = false
    /// As the provider names it; nil for a personal account. A role that cannot deploy still makes an account to look at.
    private(set) var role: String?
    /// How many projects the test fetch read; nil while not tested or after a failure.
    private(set) var projects: Int?
    var label = ""

    mutating func choose(_ p: String) {
        guard p != provider else { return }
        provider = p; team = ""; hasKey = false; forgetResults()
    }
    /// Called for every change of the key field, also when one key replaces another.
    mutating func keyChanged(given: Bool) { hasKey = given; forgetResults() }
    mutating func setTeam(_ t: String) {
        let v = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if v != team { team = v; forgetResults() }
    }
    /// An answer that arrives in another step belongs to old input and is dropped.
    mutating func checked(role r: String?) { if step == .role { role = r; roleChecked = true } }
    mutating func tested(projects n: Int?) { if step == .test { projects = n } }

    private mutating func forgetResults() {
        roleChecked = false; role = nil; projects = nil
        if step.rawValue > Step.key.rawValue { step = .key }
    }

    /// Why this step is not finished; nil when "Next" may go on. The MDM is asked in every step, so a change of its
    /// values during the assistant still stops it before the save.
    func blocker(existing: [Account], managed c: ManagedConfig) -> String? {
        if step == .done { return nil }
        if !Accounts.live.contains(provider) { return L("Choose a provider.", "Wähle einen Anbieter.") }
        if let why = SetupPolicy.refusals(provider: provider, team: team, managed: c).first { return why }
        if existing.count >= Accounts.maxCount { return L("At most \(Accounts.maxCount) accounts.", "Höchstens \(Accounts.maxCount) Konten.") }
        switch step {
        case .provider, .done: return nil
        case .key: return hasKey ? nil : L("Enter the key.", "Gib den Schlüssel ein.")
        case .role: return roleChecked ? nil : L("Check the role first.", "Prüfe zuerst die Rolle.")
        case .test: return projects != nil ? nil : L("Test the connection first.", "Teste zuerst die Verbindung.")
        case .label:
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("Give the account a label.", "Gib dem Konto ein Etikett.") }
            let before = Set(Accounts.problems(existing))
            // A stand-in id (real ones have 8 characters): an empty one is itself a problem.
            return Accounts.problems(existing + [candidate(id: "new")]).first { !before.contains($0) }
        }
    }

    @discardableResult
    mutating func advance(existing: [Account], managed c: ManagedConfig) -> Bool {
        guard step != .done, blocker(existing: existing, managed: c) == nil, let next = Step(rawValue: step.rawValue + 1) else { return false }
        step = next; return true
    }
    mutating func back() { if step != .done, let s = Step(rawValue: step.rawValue - 1) { step = s } }

    private func candidate(id: String) -> Account {
        Account(provider: provider, id: id, label: label.trimmingCharacters(in: .whitespacesAndNewlines), team: team.isEmpty ? nil : team)
    }

    /// The account to save once every step is done; nil before, and when the MDM no longer allows it.
    func account(id: String, managed c: ManagedConfig, now: Date) -> Account? {
        guard step == .done, SetupPolicy.refusals(provider: provider, team: team, managed: c).isEmpty else { return nil }
        var a = candidate(id: id)
        a.role = role; a.keySavedAt = now
        return a
    }
}

/// The demo tour is left out of screenshot and smoke runs, which pass these arguments to a Debug build.
enum Screenshots {
    static func running(_ arguments: [String]) -> Bool { arguments.contains("-open") || arguments.contains("-settings") }
}

/// The ids of QR codes taken on this iPhone (the last 20): a code works once.
enum UsedCodes {
    static let key = "usedQRCodes"
    static let keep = 20
    static func isUsed(_ id: String?, _ d: UserDefaults = .standard) -> Bool {
        guard let id, !id.isEmpty else { return false }
        return (d.stringArray(forKey: key) ?? []).contains(id)
    }
    static func mark(_ id: String?, _ d: UserDefaults = .standard) {
        guard let id, !id.isEmpty else { return }
        var ids = d.stringArray(forKey: key) ?? []
        if !ids.contains(id) { ids.append(id) }
        d.set(Array(ids.suffix(keep)), forKey: key)
    }
}

/// What a code from the Mac (or the iCloud link) holds, in words: never the keys.
enum LinkWords {
    struct Item: Equatable { let name: String; let given: Bool }
    static func items(_ k: LinkedKeys) -> [Item] {
        [Item(name: k.vercelTeam.isEmpty || k.vercel.isEmpty ? "Vercel" : L("Vercel (with team)", "Vercel (mit Team)"), given: !k.vercel.isEmpty),
         Item(name: "Render", given: !k.render.isEmpty),
         Item(name: "GitHub", given: !k.github.isEmpty)]
    }
    /// "Vercel, Render and GitHub – from the Mac, 14:05".
    static func describe(_ k: LinkedKeys) -> String {
        let names = items(k).filter(\.given).map(\.name)
        let f = ListFormatter(); f.locale = appLocale
        let list = f.string(from: names) ?? names.joined(separator: ", ")
        let time = k.updated.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        return L("\(list) – from the Mac, \(time)", "\(list) – vom Mac, \(time)")
    }
    /// "Vercel, Render (no GitHub)": which hosts the Mac hands over, and the gaps.
    static func hosts(_ k: LinkedKeys) -> String {
        let all = items(k).map { Item(name: $0.name == "Render" || $0.name == "GitHub" ? $0.name : "Vercel", given: $0.given) }
        let given = all.filter(\.given).map(\.name), missing = all.filter { !$0.given }.map(\.name)
        if given.isEmpty { return L("No keys", "Keine Schlüssel") }
        let f = ListFormatter(); f.locale = appLocale
        let gap = f.string(from: missing) ?? missing.joined(separator: ", ")
        return given.joined(separator: ", ") + (missing.isEmpty ? "" : L(" (no \(gap))", " (kein \(gap))"))
    }
    /// Keys from the Mac older than this are worth syncing again.
    static let staleDays = 30
    static func stale(_ updated: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(updated) > Double(staleDays) * 86_400 }
}

/// The connect sheet looks for the Mac's keys every 5 seconds, for 10 minutes at most; after 2 minutes it shows a checklist.
enum LinkPolling {
    static let every: TimeInterval = 5
    static let giveUpAfter: TimeInterval = 600
    static let helpAfter: TimeInterval = 120
    static func goOn(since start: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(start) < giveUpAfter }
    static func showHelp(since start: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(start) >= helpAfter }
}
