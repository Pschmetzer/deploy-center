// The questions before a deploy or a rollback, and the keyboard commands of the window.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// The questions before a deploy or a rollback, asked in one place for the list, the details,
/// VoiceOver actions, the context menu and the keyboard.
@MainActor
final class Asks: ObservableObject {
    @Published var deploy: PhoneProject?
    /// Several waiting projects at once: one question, one Face ID.
    @Published var deployAll: [PhoneProject]?
    @Published var rollback: (project: PhoneProject, target: RollbackTarget)?
    /// The project whose rollback target is being looked up.
    @Published var finding: String?
    /// Rollback targets already looked up, with what was live then; the button names them.
    @Published var found: [String: (live: String?, target: RollbackTarget)] = [:]

    /// The project the window shows; a rollback target found after it changed is not asked about any more (IDEEN-74 ui 1659).
    /// Set by the window whenever its selection changes; not published, nothing redraws for it.
    var shownKey: String?
    /// A question is open: no second one on top of it (⌘D while the rollback question shows).
    var busy: Bool { deploy != nil || deployAll != nil || rollback != nil }

    func askRollback(_ p: PhoneProject, _ store: PhoneStore) {
        guard finding == nil else {
            store.say(L("Already looking for the previous deploy …", "Die Suche nach dem vorigen Deploy läuft schon …")); return
        }
        guard !busy, !store.locked else { return }
        finding = p.key
        let before = shownKey
        Task {
            defer { finding = nil }
            // Only this project's note goes: another project's error stays (IDEEN-74 ui 1657).
            store.clearMessage(about: p.key)
            // From the list's menu or a VoiceOver action there is nothing else to see while it looks (IDEEN-74 ui 1658).
            let looking = L("Looking for the previous deploy of \(p.shownName) …", "Suche den vorigen Deploy von \(p.shownName) …")
            if store.message == nil { store.say(looking, project: p.key) }
            let t = await store.rollbackTarget(p)
            if store.message == looking { store.clearMessage() }
            found[p.key] = t.map { (p.liveId, $0) }
            // Locked meanwhile, another question open or another project opened: no late question out of context.
            guard !store.locked, !busy, shownKey == before else { return }
            if let t { rollback = (p, t) }
            else if store.message == nil { store.say(L("No earlier successful deploy found to roll back to.", "Kein früherer erfolgreicher Deploy zum Zurückrollen gefunden.")) }
        }
    }
    /// Offline: off, and the list says why (a banner), instead of a deploy that fails after the question.
    /// Locked: off too, so no VoiceOver action or key reaches a deploy behind the lock screen.
    /// The role changed while a question is open (Settings, MDM): a question the role no longer allows is closed (IDEEN-74 enterprise 650).
    func dropRefused(_ store: PhoneStore) {
        let e = Roles.current()
        let closed = (deploy != nil && !e.may(.deploy)) || (deployAll != nil && !e.may(.bulkDeploy)) || (rollback != nil && !e.may(.rollback))
        guard closed else { return }
        if deploy != nil && !e.may(.deploy) { deploy = nil }
        if deployAll != nil && !e.may(.bulkDeploy) { deployAll = nil }
        if rollback != nil && !e.may(.rollback) { rollback = nil }
        store.say(L("Your role changed: the question was closed.", "Deine Rolle hat sich geändert: Die Frage wurde geschlossen."), error: true)
    }
    /// Why the rollback question of a notification cannot open now; nil: it can.
    func rollbackBlocked(_ p: PhoneProject, _ store: PhoneStore) -> String? {
        if let why = Roles.refusal(.rollback, Roles.current(), managed: .current, project: p.name, bulk: nil) { return why }
        if store.offline { return L("This iPhone is offline.", "Dieses iPhone ist offline.") }
        if p.paused { return L("It is paused.", "Es ist pausiert.") }
        if p.building || store.running[p.key] != nil { return L("A build is running.", "Ein Build läuft gerade.") }
        if p.neverDeployed { return L("It was never deployed.", "Es wurde noch nie deployt.") }
        return busy ? L("Another question is open.", "Eine andere Frage ist offen.") : nil
    }
    func canDeploy(_ p: PhoneProject, _ store: PhoneStore) -> Bool { p.deployable && !p.building && store.running[p.key] == nil && !store.offline && !store.locked && Roles.current().may(.deploy) }
    func canRollBack(_ p: PhoneProject, _ store: PhoneStore) -> Bool {
        finding == nil && !p.paused && !p.building && !p.neverDeployed && store.running[p.key] == nil && !store.offline && !store.locked && Roles.current().may(.rollback)
    }
}

/// What the keyboard shortcuts of the focused window act on (iPad with a keyboard).
struct DeployActions {
    let reload: () -> Void
    let settings: () -> Void
    /// With a selected project: opens the question, or says why it cannot start now (IDEEN-74 ui 1509).
    let deploy: (() -> Void)?
    /// Opens the question for every waiting project; nil when none can be deployed.
    var deployAll: (() -> Void)? = nil
    /// A load runs: ⌘R waits.
    var loading = false
    /// Why ⌘D does not deploy now; nil when it does.
    var deployBlocked: String? = nil
    /// Opens the rollback question; Face ID stays (IDEEN-74 ui 1506).
    var rollback: (() -> Void)? = nil
    var openDomain: (() -> Void)? = nil
    /// The selected project's live commit; nil without one.
    var copySHA: (() -> Void)? = nil
    /// Opens the selected project's newest build log; nil without one.
    var log: (() -> Void)? = nil
    var recent: (() -> Void)? = nil
    /// "Lock now", with the app lock on (IDEEN-74 ui 1566).
    var lock: (() -> Void)? = nil
    var shortcuts: (() -> Void)? = nil
}
extension FocusedValues {
    @Entry var deployActions: DeployActions?
}

struct DeployCommands: Commands {
    @FocusedValue(\.deployActions) private var actions
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(actions?.loading == true ? L("Loading …", "Lädt …") : L("Reload", "Neu laden")) { actions?.reload() }
                .keyboardShortcut("r").disabled(actions == nil || actions?.loading == true)
            Button(L("Recent deploys", "Letzte Deploys")) { actions?.recent?() }
                .keyboardShortcut("y").disabled(actions?.recent == nil)
            if actions?.lock != nil { Button(L("Lock now", "Jetzt sperren")) { actions?.lock?() } }
        }
        // A menu of its own: deploying is no "File" command; found in the ⌘-hold overview (IDEEN-74 ui 1578).
        CommandMenu(L("Project", "Projekt")) {
            Button(actions?.deployBlocked == nil ? L("Deploy …", "Deployen …") : L("Deploy … (not now)", "Deployen … (gerade nicht)")) { actions?.deploy?() }
                .keyboardShortcut("d").disabled(actions?.deploy == nil)
            // Opens only the question for all of them; Face ID still starts them.
            Button(L("Deploy all waiting …", "Alle wartenden deployen …")) { actions?.deployAll?() }
                .keyboardShortcut("d", modifiers: [.command, .option]).disabled(actions?.deployAll == nil)
            Button(L("Roll back …", "Zurückrollen …")) { actions?.rollback?() }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(actions?.rollback == nil)
            Button(L("Copy live SHA", "Live-SHA kopieren")) { actions?.copySHA?() }
                .keyboardShortcut("c", modifiers: [.command, .option]).disabled(actions?.copySHA == nil)
            Button(L("Open the domain", "Domain öffnen")) { actions?.openDomain?() }
                .keyboardShortcut("o").disabled(actions?.openDomain == nil)
            Button(L("Build log", "Build-Log")) { actions?.log?() }
                .keyboardShortcut("l").disabled(actions?.log == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button(L("Settings …", "Einstellungen …")) { actions?.settings() }
                .keyboardShortcut(",").disabled(actions == nil)
        }
        // Help: the shortcuts and the documentation (IDEEN-74 ui 1579).
        CommandGroup(replacing: .help) {
            Button(L("Keyboard shortcuts", "Tastaturkürzel")) { actions?.shortcuts?() }.disabled(actions?.shortcuts == nil)
            Button(L("Documentation", "Dokumentation")) {
                UIApplication.shared.open(URL(string: appIsGerman ? "https://deploycenter.app/de/docs/iphone/" : "https://deploycenter.app/docs/iphone/")!)
            }
        }
    }
}

extension View {
    /// The deploy and rollback questions; `asks` says which one is open.
    func deployQuestions(store: PhoneStore, asks: Asks) -> some View { modifier(DeployQuestions(store: store, asks: asks)) }
}

struct DeployQuestions: ViewModifier {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks

    func body(content: Content) -> some View {
        let all = asks.deployAll ?? []
        // Projects already on their newest commit are skipped: a build would change nothing.
        let fresh = all.filter { !$0.upToDate }, skipped = all.count - fresh.count
        content
            // The gate asked when the question opens (reads only): the lock shows before the tap.
            .onChange(of: asks.deploy?.key) { _, key in
                if key != nil, let p = asks.deploy { Task { await store.precheckDeploy(p) } }
            }
            // A sheet, not a system dialog: only there the target can show large and in colour (AskSheet).
            // Deploy all: each is checked as the sheet opens, so the locked ones are named before the tap.
            .onChange(of: asks.deployAll?.map(\.key)) { _, keys in
                guard keys != nil else { return }
                let waiting = (asks.deployAll ?? []).filter { !$0.upToDate }
                Task { for p in waiting where asks.deployAll != nil { await store.precheckDeploy(p, checkLog: false) } }
            }
            .sheet(isPresented: Binding(get: { asks.deploy != nil }, set: { if !$0 { asks.deploy = nil } })) {
                if let p = asks.deploy { DeploySheet(store: store, p: p) { asks.deploy = nil } }
            }
            .sheet(isPresented: Binding(get: { asks.deployAll != nil }, set: { if !$0 { asks.deployAll = nil } })) {
                deployAllSheet(fresh, skipped: skipped)
            }
            .ask(L("Roll back \(asks.rollback?.project.shownName ?? "") on \(asks.rollback?.project.provider.rawValue ?? "")?", "\(asks.rollback?.project.shownName ?? "") auf \(asks.rollback?.project.provider.rawValue ?? "") zurückrollen?"),
                 isPresented: Binding(get: { asks.rollback != nil }, set: { if !$0 { asks.rollback = nil } }), presenting: asks.rollback) { r in
                Button(L("Roll back with \(store.unlockName)", "Mit \(store.unlockName) zurückrollen"), role: .destructive) { Task { await store.rollback(r.project, to: r.target) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { r in
                // Rolling back stays allowed in a freeze; the question says it first.
                Text((DetailActionSection.freezeNote(store.feed).map { $0 + "\n" } ?? "") + Self.rollbackText(r.project, r.target))
            }
    }

    /// "Deploy all", in steps of its own: as one expression inside `body` the compiler gave up on it.
    private func deployAllSheet(_ fresh: [PhoneProject], skipped: Int) -> some View {
        let n = fresh.count
        let count: String = plural(n, ("project", "Projekt"), ("projects", "Projekte"))
        let typing = Self.typing(L("Type \(n) to confirm", "Zum Bestätigen \(n) eintippen")) { TeamDaily.confirms(typed: $0, count: n) }
        return AskSheet(title: L("Deploy \(count)?", "\(count) deployen?"), target: count,
                        lines: Self.allLines(fresh, skipped: skipped, store: store), names: fresh.map(\.shownName),
                        confirm: L("Deploy \(n)", "\(n) deployen"), disabled: fresh.isEmpty, mustType: typing) {
            asks.deployAll = nil; Task { await store.deployMany(fresh) }
        } cancel: { asks.deployAll = nil }
    }

    /// What the sheet asks to type, when the switch in Settings or the MDM's typeToConfirm wants it; else nil.
    static func typing(_ prompt: String, _ matches: @escaping (String) -> Bool) -> (prompt: String, matches: (String) -> Bool)? {
        ManagedConfig.current.typesToConfirm(user: UserDefaults.standard.bool(forKey: "typeToConfirm")) ? (prompt, matches) : nil
    }

    /// Hints start with "Note:" rather than an emoji, which VoiceOver reads as a word of its own.
    static func noted(_ text: String) -> String { text.replacingOccurrences(of: "⚠️ ", with: L("Note: ", "Hinweis: ")) }

    /// The lines under "Deploy all": the sum of changes, the cost, what is skipped and the warnings.
    static func allLines(_ fresh: [PhoneProject], skipped: Int, store: PhoneStore) -> [String] {
        let commits = fresh.compactMap(\.pendingCommits).reduce(0, +), prs = fresh.compactMap(\.pendingPRs).reduce(0, +)
        var out: [String] = []
        // The locked ones first: they will not go out.
        let locked = fresh.filter { store.gateLocks[$0.key] != nil }.map(\.shownName).joined(separator: ", ")
        if !locked.isEmpty { out.append(L("Note: Locked, will not be deployed: \(locked)", "Hinweis: Gesperrt, wird nicht deployt: \(locked)")) }
        if commits > 0 {
            out.append(prs > 0 ? L("\(plural(commits, ("commit", "Commit"), ("commits", "Commits"))) from \(plural(prs, ("PR", "PR"), ("PRs", "PRs"))) in all.",
                                   "Insgesamt \(plural(commits, ("commit", "Commit"), ("commits", "Commits"))) aus \(plural(prs, ("PR", "PR"), ("PRs", "PRs"))).")
                     : L("\(plural(commits, ("commit", "Commit"), ("commits", "Commits"))) in all.", "Insgesamt \(plural(commits, ("commit", "Commit"), ("commits", "Commits")))."))
        }
        out.append(L("Each build can cost build minutes. One \(store.unlockName) question for all.",
                     "Jeder Build kann Build-Minuten kosten. Eine Bestätigung mit \(store.unlockName) für alle."))
        if skipped > 0 {
            out.append(skipped == 1 ? L("1 is up to date and is skipped.", "1 ist schon aktuell und wird übersprungen.")
                                    : L("\(skipped) are up to date and are skipped.", "\(skipped) sind schon aktuell und werden übersprungen."))
        }
        // A first deploy is named apart: "waiting" does not say that it never went live (IDEEN-74 ui 20).
        out += [DeployAllLabel.neverLine(fresh.filter(\.neverDeployed).map(\.shownName)), DeployWarnings.window() ?? DeployWarnings.night(), DeployWarnings.many(fresh)]
            .compactMap { $0 }.map { L("Note: ", "Hinweis: ") + $0 }
        return out
    }

    /// What goes live again, what is live now, and what the host does after it.
    static func rollbackText(_ p: PhoneProject, _ t: RollbackTarget) -> String {
        var out = HistoryInsight.describe(t)
        if let sha = p.liveSha {
            let msg = p.liveMsg.map { L(" “\($0)”", " „\($0)“") } ?? ""
            out += "\n" + L("Live now: \(sha.prefix(7))\(msg).", "Jetzt live: \(sha.prefix(7))\(msg).")
        }
        switch p.provider {
        case .render: out += "\n" + L("Render builds this commit again; this takes a few minutes.", "Render baut diesen Commit neu; das dauert einige Minuten.")
        case .vercel: out += "\n" + L("Vercel then stops promoting new production deploys automatically until you promote one again.",
                                       "Vercel stellt danach neue Produktions-Deploys nicht mehr automatisch live, bis du wieder einen freigibst.")
        }
        return out
    }
}

/// The question before one deploy. It watches the store itself, so a lock of the deploy gate that arrives while it is
/// open takes the button away.
private struct DeploySheet: View {
    @ObservedObject var store: PhoneStore
    let p: PhoneProject
    let close: () -> Void
    /// The checks of the commit that would go live, once GitHub answered.
    @State private var checks: OpenPull.Checks?

    var body: some View {
        // Already on the newest commit: say so, as the Mac app does; a build changes nothing and costs minutes.
        let nothingNew = p.upToDate
        // The deploy gate's lock (team rules, approvals), shown before the tap: a deploy it refuses has no button to Face ID.
        let locked = store.gateLocks[p.key]
        let summary = nothingNew ? [L("\(p.shownName) is already on the newest commit. A new build uses build minutes and changes nothing that is live.",
                                      "\(p.shownName) ist schon auf dem neuesten Stand. Ein neuer Build verbraucht Build-Minuten und ändert nichts am Live-Stand.")]
                                 : DeployQuestions.noted(p.deploySummary).components(separatedBy: "\n")
        // Only hints (the person's own commits, a nearly used up budget): neither stops the deploy.
        let own = nothingNew ? nil : OwnCommits.note(authors: (p.pendingInfo?.commits ?? []).map { $0.login ?? "" }, me: GateCache.login?.login ?? "")
        let budget = ManagedConfig.current.costs(user: true) ? store.feed.flatMap { $0.fresh() ? CostLogic.budgetHint(percent: $0.budget?.percent) : nil } : nil
        // When the rules were checked and who has approved: the question does not rest on an old answer unseen.
        var checked: [String] = []
        if let c = store.gateChecks[p.key] {
            if !c.approvers.isEmpty && !NameMask.on {
                let names = c.approvers.joined(separator: ", ")
                checked.append(L("Approved by \(names)", "Freigegeben von \(names)"))
            }
            if let note = c.note { checked.append(note) }
            let time = c.at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
            checked.append(L("Rules checked at \(time)", "Regeln geprüft um \(time)"))
        }
        // Who is on call today, from the Mac's feed; a name, so not while names are hidden.
        let oncall = store.feed.flatMap { f in f.fresh() && !NameMask.on ? f.oncall?.name : nil }.map { L("On call today: \($0)", "Bereitschaft heute: \($0)") }
        // Who wrote what waits, and what CI says about the newest commit: both only hints.
        let authors = nothingNew || NameMask.on ? nil : WaitingAuthors.line((p.pendingInfo?.commits ?? []).map { PrivacyMode.shownAuthor($0.author) })
        let ci = checks.map(WaitingAuthors.checks)
        let secret = nothingNew || store.ignoreLink ? nil : store.feed.flatMap { FeedWords.secretNote($0, platform: p.provider.rawValue, name: p.name, hideNames: NameMask.on) }
        let question = summary + [secret, authors, ci, own, budget, oncall].compactMap { $0 } + checked
        // The usual reason for building the same commit again on Render: a stale build cache.
        var cache: (String, () -> Void)?
        if nothingNew && p.provider == .render && locked == nil {
            cache = (L("Build without cache with \(store.unlockName)", "Mit \(store.unlockName) ohne Build-Cache bauen"),
                     { close(); Task { await store.deploy(p, clearCache: true) } })
        }
        let confirm = nothingNew ? L("Build anyway with \(store.unlockName)", "Mit \(store.unlockName) trotzdem bauen")
                                 : L("Deploy with \(store.unlockName)", "Mit \(store.unlockName) deployen")
        return AskSheet(title: nothingNew ? L("Nothing new to deploy", "Nichts Neues zu deployen") : L("Deploy \(p.shownName) on \(p.provider.rawValue)?", "\(p.shownName) auf \(p.provider.rawValue) deployen?"),
                        target: p.shownName + " · " + p.provider.rawValue, lines: question + (locked?.lines ?? []), names: [],
                        confirm: locked == nil ? confirm : nil, extra: cache,
                        mustType: DeployQuestions.typing(L("Type \(p.shownName) to confirm", "Zum Bestätigen \(p.shownName) eintippen")) {
                            TeamDaily.confirms(typed: $0, project: p.shownName)
                        }) {
            close(); Task { await store.deploy(p) }
        } cancel: { close() }
        .task { checks = await store.headChecks(p) }
    }
}

extension View {
    /// A question as an alert on the iPad (a confirmation dialog there is a popover with no anchor), else as a dialog from below.
    @ViewBuilder func ask<T, A: View, M: View>(_ title: String, isPresented: Binding<Bool>, presenting: T?,
                                               @ViewBuilder actions: @escaping (T) -> A, @ViewBuilder message: @escaping (T) -> M) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            alert(title, isPresented: isPresented, presenting: presenting, actions: actions, message: message)
        } else {
            confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible, presenting: presenting, actions: actions, message: message)
        }
    }
}
