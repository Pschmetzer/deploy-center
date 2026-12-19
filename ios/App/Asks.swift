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

    func askRollback(_ p: PhoneProject, _ store: PhoneStore) {
        guard finding == nil else { return }
        finding = p.key
        let before = shownKey
        Task {
            defer { finding = nil }
            // Only this project's note goes: another project's error stays (IDEEN-74 ui 1657).
            store.clearMessage(about: p.key)
            // From the list's menu or a VoiceOver action there is nothing else to see while it looks (IDEEN-74 ui 1658).
            if store.message == nil { store.say(L("Looking for the previous deploy …", "Suche den vorigen Deploy …"), project: p.key) }
            let t = await store.rollbackTarget(p)
            if store.message == L("Looking for the previous deploy …", "Suche den vorigen Deploy …") { store.clearMessage() }
            // Locked meanwhile, or another project opened: no late question out of context.
            guard !store.locked, shownKey == before else { return }
            if let t { rollback = (p, t) }
            else if store.message == nil { store.say(L("No earlier successful deploy found to roll back to.", "Kein früherer erfolgreicher Deploy zum Zurückrollen gefunden.")) }
        }
    }
    /// Offline: off, and the list says why (a banner), instead of a deploy that fails after the question.
    func canDeploy(_ p: PhoneProject, _ store: PhoneStore) -> Bool { p.deployable && !p.building && store.running[p.key] == nil && !store.offline }
    func canRollBack(_ p: PhoneProject, _ store: PhoneStore) -> Bool {
        finding == nil && !p.paused && !p.building && !p.neverDeployed && store.running[p.key] == nil && !store.offline
    }
}

/// What the keyboard shortcuts of the focused window act on (iPad with a keyboard).
struct DeployActions {
    let reload: () -> Void
    let settings: () -> Void
    /// With a selected project: opens the question, or says why it cannot start now (IDEEN-74 ui 1509).
    let deploy: (() -> Void)?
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
        CommandGroup(after: .newItem) {
            Button(L("Reload", "Neu laden")) { actions?.reload() }
                .keyboardShortcut("r").disabled(actions == nil)
            Button(L("Recent deploys", "Letzte Deploys")) { actions?.recent?() }
                .keyboardShortcut("y").disabled(actions?.recent == nil)
            if actions?.lock != nil { Button(L("Lock now", "Jetzt sperren")) { actions?.lock?() } }
        }
        // The project's commands in a menu of their own: found in the ⌘-hold overview (IDEEN-74 ui 1578).
        CommandMenu(L("Project", "Projekt")) {
            Button(actions?.deployBlocked == nil ? L("Deploy …", "Deployen …") : L("Deploy … (not now)", "Deployen … (gerade nicht)")) { actions?.deploy?() }
                .keyboardShortcut("d").disabled(actions?.deploy == nil)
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

    func body(content: Content) -> some View {
        let p = asks.deploy
        // Already on the newest commit: say so, as the Mac app does; a build changes nothing and costs minutes.
        let nothingNew = p?.upToDate ?? false
        content
            .confirmationDialog(nothingNew ? L("Nothing new to deploy", "Nichts Neues zu deployen")
                                           : L("Deploy \(p?.shownName ?? "")?", "\(p?.shownName ?? "") deployen?"),
                                isPresented: Binding(get: { asks.deploy != nil }, set: { if !$0 { asks.deploy = nil } }),
                                titleVisibility: .visible, presenting: p) { p in
                Button(nothingNew ? L("Build anyway with \(store.unlockName)", "Mit \(store.unlockName) trotzdem bauen") : L("Deploy with \(store.unlockName)", "Mit \(store.unlockName) deployen")) { Task { await store.deploy(p) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { p in
                if nothingNew {
                    Text(L("\(p.shownName) is already on the newest commit. A new build uses build minutes and changes nothing that is live.",
                           "\(p.shownName) ist schon auf dem neuesten Stand. Ein neuer Build verbraucht Build-Minuten und ändert nichts am Live-Stand."))
                } else {
                    Text(p.deploySummary)
                }
            }
            .confirmationDialog(L("Deploy \(asks.deployAll?.count ?? 0) projects?", "\(asks.deployAll?.count ?? 0) Projekte deployen?"),
                                isPresented: Binding(get: { asks.deployAll != nil }, set: { if !$0 { asks.deployAll = nil } }),
                                titleVisibility: .visible, presenting: asks.deployAll) { all in
                Button(L("Deploy \(all.count)", "\(all.count) deployen")) { Task { await store.deployMany(all) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { all in
                Text(PhoneProject.nameList(all.map(\.shownName)) + L(". Each build can cost build minutes. One \(store.unlockName) question for all.",
                                                                  ". Jeder Build kann Build-Minuten kosten. Eine Bestätigung mit \(store.unlockName) für alle.")
                     // A first deploy is named apart: "waiting" does not say that it never went live (IDEEN-74 ui 20).
                     + [DeployAllLabel.neverLine(all.filter(\.neverDeployed).map(\.shownName)), DeployWarnings.window(), DeployWarnings.many(all)]
                        .compactMap { $0 }.map { "\n⚠️ " + $0 }.joined())
            }
            .confirmationDialog(L("Roll back \(asks.rollback?.project.shownName ?? "")?", "\(asks.rollback?.project.shownName ?? "") zurückrollen?"),
                                isPresented: Binding(get: { asks.rollback != nil }, set: { if !$0 { asks.rollback = nil } }),
                                titleVisibility: .visible, presenting: asks.rollback) { r in
                Button(L("Roll back with \(store.unlockName)", "Mit \(store.unlockName) zurückrollen"), role: .destructive) { Task { await store.rollback(r.project, to: r.target) } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { r in
                Text(Self.describe(r.target))
            }
    }

    /// "a1b2c3d “Fix the header”, from 3 days ago"; without a commit the deploy id names it.
    static func describe(_ t: RollbackTarget) -> String {
        var what = t.sha.map { String($0.prefix(7)) } ?? String(t.id.prefix(24))
        if let m = t.title, !m.isEmpty { what += " “\(m)”" }
        if let d = t.at { what += L(", from ", ", vom ") + d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)) }
        return L("The previous deploy goes live again: \(what).", "Der vorige Deploy geht wieder live: \(what).")
    }
}
