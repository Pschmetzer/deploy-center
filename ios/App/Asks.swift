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
    func canDeploy(_ p: PhoneProject, _ store: PhoneStore) -> Bool { p.deployable && !p.building && store.running[p.key] == nil && !store.offline && !store.locked }
    func canRollBack(_ p: PhoneProject, _ store: PhoneStore) -> Bool {
        finding == nil && !p.paused && !p.building && !p.neverDeployed && store.running[p.key] == nil && !store.offline && !store.locked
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
                .disabled(actions?.rollback == nil)
            Button(L("Open the domain", "Domain öffnen")) { actions?.openDomain?() }
                .keyboardShortcut("o").disabled(actions?.openDomain == nil)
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

    /// More than this many hints, or more names than "and 7 more" hides: a sheet with a list instead of a dialog.
    static let dialogLines = 4, dialogNames = 5

    func body(content: Content) -> some View {
        let p = asks.deploy
        // Already on the newest commit: say so, as the Mac app does; a build changes nothing and costs minutes.
        let nothingNew = p?.upToDate ?? false
        // The deploy gate's lock (team rules, approvals), shown before the tap: a deploy it refuses has no button to Face ID.
        let locked = p.flatMap { store.gateLocks[$0.key] }
        let lockLines = locked?.lines ?? []
        let summary = p.map { Self.noted($0.deploySummary).components(separatedBy: "\n") } ?? []
        // Dialog or sheet by the summary alone: a lock that arrives while the question is open must not switch (and close) it.
        let longDeploy = !nothingNew && summary.count > Self.dialogLines
        let lines = summary + lockLines
        let all = asks.deployAll ?? []
        // Projects already on their newest commit are skipped: a build would change nothing.
        let fresh = all.filter { !$0.upToDate }, skipped = all.count - fresh.count
        let longAll = all.count > Self.dialogNames
        content
            .ask(nothingNew ? L("Nothing new to deploy", "Nichts Neues zu deployen") : L("Deploy \(p?.shownName ?? "")?", "\(p?.shownName ?? "") deployen?"),
                 isPresented: Binding(get: { asks.deploy != nil && !longDeploy }, set: { if !$0 { asks.deploy = nil } }), presenting: p) { p in
                if locked == nil {
                    Button(nothingNew ? L("Build anyway with \(store.unlockName)", "Mit \(store.unlockName) trotzdem bauen") : L("Deploy with \(store.unlockName)", "Mit \(store.unlockName) deployen")) { Task { await store.deploy(p) } }
                }
                // The usual reason for building the same commit again on Render: a stale build cache.
                if nothingNew && p.provider == .render && locked == nil {
                    Button(L("Build without cache with \(store.unlockName)", "Mit \(store.unlockName) ohne Build-Cache bauen")) { Task { await store.deploy(p, clearCache: true) } }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { p in
                if nothingNew {
                    Text(([L("\(p.shownName) is already on the newest commit. A new build uses build minutes and changes nothing that is live.",
                             "\(p.shownName) ist schon auf dem neuesten Stand. Ein neuer Build verbraucht Build-Minuten und ändert nichts am Live-Stand.")]
                          + lockLines).joined(separator: "\n"))
                } else {
                    Text(([Self.noted(p.deploySummary)] + lockLines).joined(separator: "\n"))
                }
            }
            // The gate asked when the question opens (reads only): the lock shows before the tap.
            .onChange(of: asks.deploy?.key) { _, key in
                if key != nil, let p = asks.deploy { Task { await store.precheckDeploy(p) } }
            }
            // Many hints: every one readable before Face ID, in a sheet that scrolls.
            .sheet(isPresented: Binding(get: { asks.deploy != nil && longDeploy }, set: { if !$0 { asks.deploy = nil } })) {
                if let p {
                    AskSheet(title: L("Deploy \(p.shownName)?", "\(p.shownName) deployen?"), lines: lines, names: [],
                             confirm: L("Deploy with \(store.unlockName)", "Mit \(store.unlockName) deployen"), canConfirm: locked == nil) {
                        asks.deploy = nil; Task { await store.deploy(p) }
                    } cancel: { asks.deploy = nil }
                }
            }
            .ask(L("Deploy \(plural(fresh.count, ("project", "Projekt"), ("projects", "Projekte")))?", "\(plural(fresh.count, ("project", "Projekt"), ("projects", "Projekte"))) deployen?"),
                 isPresented: Binding(get: { asks.deployAll != nil && !longAll }, set: { if !$0 { asks.deployAll = nil } }), presenting: asks.deployAll) { _ in
                Button(L("Deploy \(fresh.count)", "\(fresh.count) deployen")) { Task { await store.deployMany(fresh) } }.disabled(fresh.isEmpty)
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { _ in
                Text(PhoneProject.nameList(fresh.map(\.shownName)) + ". " + Self.allLines(fresh, skipped: skipped, store: store).joined(separator: "\n"))
            }
            .sheet(isPresented: Binding(get: { asks.deployAll != nil && longAll }, set: { if !$0 { asks.deployAll = nil } })) {
                AskSheet(title: L("Deploy \(plural(fresh.count, ("project", "Projekt"), ("projects", "Projekte")))?", "\(plural(fresh.count, ("project", "Projekt"), ("projects", "Projekte"))) deployen?"),
                         lines: Self.allLines(fresh, skipped: skipped, store: store), names: fresh.map(\.shownName),
                         confirm: L("Deploy \(fresh.count)", "\(fresh.count) deployen")) {
                    asks.deployAll = nil; Task { await store.deployMany(fresh) }
                } cancel: { asks.deployAll = nil }
            }
            .ask(L("Roll back \(asks.rollback?.project.shownName ?? "")?", "\(asks.rollback?.project.shownName ?? "") zurückrollen?"),
                 isPresented: Binding(get: { asks.rollback != nil }, set: { if !$0 { asks.rollback = nil } }), presenting: asks.rollback) { r in
                Button(L("Roll back with \(store.unlockName)", "Mit \(store.unlockName) zurückrollen"), role: .destructive) { Task { await store.rollback(r.project, to: r.target) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { r in
                Text(Self.rollbackText(r.project, r.target))
            }
    }

    /// Hints start with "Note:" rather than an emoji, which VoiceOver reads as a word of its own.
    static func noted(_ text: String) -> String { text.replacingOccurrences(of: "⚠️ ", with: L("Note: ", "Hinweis: ")) }

    /// The lines under "Deploy all": the sum of changes, the cost, what is skipped and the warnings.
    static func allLines(_ fresh: [PhoneProject], skipped: Int, store: PhoneStore) -> [String] {
        let commits = fresh.compactMap(\.pendingCommits).reduce(0, +), prs = fresh.compactMap(\.pendingPRs).reduce(0, +)
        var out: [String] = []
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
        out += [DeployAllLabel.neverLine(fresh.filter(\.neverDeployed).map(\.shownName)), DeployWarnings.window(), DeployWarnings.many(fresh)]
            .compactMap { $0 }.map { L("Note: ", "Hinweis: ") + $0 }
        return out
    }

    /// What goes live again, what is live now, and what the host does after it.
    static func rollbackText(_ p: PhoneProject, _ t: RollbackTarget) -> String {
        var out = describe(t)
        if let sha = p.liveSha {
            let msg = p.liveMsg.map { " “\($0)”" } ?? ""
            out += "\n" + L("Live now: \(sha.prefix(7))\(msg).", "Jetzt live: \(sha.prefix(7))\(msg).")
        }
        switch p.provider {
        case .render: out += "\n" + L("Render builds this commit again; this takes a few minutes.", "Render baut diesen Commit neu; das dauert einige Minuten.")
        case .vercel: out += "\n" + L("Vercel then stops promoting new production deploys automatically until you promote one again.",
                                       "Vercel stellt danach neue Produktions-Deploys nicht mehr automatisch live, bis du wieder einen freigibst.")
        }
        return out
    }

    /// "a1b2c3d “Fix the header”, from Dec 3, 2:05 PM (3 days ago)"; without a commit "the deploy from Dec 3, 2:05 PM".
    static func describe(_ t: RollbackTarget, now: Date = Date()) -> String {
        let when = t.at.map { d in
            d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale))
                + " (" + d.formatted(Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide, locale: appLocale)) + ")"
        }
        guard let sha = t.sha else {
            var what = when.map { L("the deploy from \($0)", "der Deploy vom \($0)") } ?? L("the deploy before", "der Deploy davor")
            if let m = t.title, !m.isEmpty { what += " “\(m)”" }
            return L("The previous deploy goes live again: \(what).", "Der vorige Deploy geht wieder live: \(what).")
        }
        var what = String(sha.prefix(7))
        if let m = t.title, !m.isEmpty { what += " “\(m)”" }
        if let when { what += L(", from ", ", vom ") + when }
        return L("The previous deploy goes live again: \(what).", "Der vorige Deploy geht wieder live: \(what).")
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
