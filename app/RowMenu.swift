import SwiftUI
import AppKit

// MARK: - The menus of a row in the main window

extension ContentView {
    /// The error (already masked) with commit, page and the last three deploys from the history, ready for a ticket.
    static func ticket(_ i: Item, error: String, journal: [JournalEntry]) -> String {
        var lines = [error]
        if !Demo.on {
            if let sha = i.headSha, !sha.isEmpty { lines.append("Branch head: " + String(sha.prefix(7))) }
            if let u = i.dashboardURL { lines.append("Log: " + u.absoluteString) }
        }
        let mine = journal.filter { $0.name == i.name && $0.platform.lowercased() == i.platform.cli }
        let last = mine.sorted { $0.at > $1.at }.prefix(3)
        if !last.isEmpty {
            lines.append(L("Last deploys:", "Letzte Deploys:"))
            for e in last {
                let sha = Demo.on ? "" : (e.sha.map { " " + String($0.prefix(7)) } ?? "")
                lines.append("- " + uiDate(e.at, date: .numeric, time: .shortened) + " " + e.result + sha)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The menu of a row, shown on right click.
    func rowMenu(_ item: Item, _ act: @escaping RowAct) -> RowMenuView {
        RowMenuView(m: RowMenuModel(item: item, store: store, confirmSingle: confirmSingle, act: act))
    }

    /// What the menu, the spoken actions and the row's buttons ask of the window.
    func perform(_ action: RowAction, _ item: Item) {
        switch action {
        case .tick: tick(item)
        case .retry: retryRow(item, ask: confirmSingle)
        case .ask: askDeployItem = item
        case .deploy: deployOne(item)
        case .unchanged: unchangedItem = item
        case .askClearCache: retryJob = Store.Job(item: item, clearCache: true); askDeployItem = item
        case .deployClearCache: deployOne(item, clearCache: true)
        case .preview: deployOne(item, preview: true)
        case .deployMerged:
            if !item.selected { store.toggle(item.platform, item.id) }
            confirming = true
        case .rollback: rollbackItem = item
        case .somethingWrong: somethingWrongItem = item
        case .linkRepo(let text): linkRepoText = text; linkRepoError = nil; linkRepoItem = item
        case .log: logItem = item
        case .detail: detailItem = item
        case .window: openWindow(id: "project", value: Store.key(item))
        case .note: noteText = store.note(item) ?? ""; noteItem = item
        case .pages: pathText = store.healthPath(item); siteText = store.siteText(item); pathItem = item
        case .budget: budgetText = ListKeys.budgetDraft(store.projectBudget(item)); budgetItem = item
        }
    }
}

enum RowAction {
    case tick, retry, ask, deploy, unchanged, askClearCache, deployClearCache, preview, deployMerged, rollback, somethingWrong
    case linkRepo(String), log, detail, window, note, pages, budget
}

/// Made once where the list is built: a closure made per row would hold its own copy of ContentView.
typealias RowAct = (RowAction, Item) -> Void

/// The menu's inputs behind one reference. Every button's closure copies the view it is built in: as methods of
/// ContentView, each of the menu's buttons kept its own copy of that whole view, about 700 KB per row.
@MainActor final class RowMenuModel {
    let item: Item
    let store: Store
    let confirmSingle: Bool
    let act: RowAct
    init(item: Item, store: Store, confirmSingle: Bool, act: @escaping RowAct) {
        self.item = item; self.store = store; self.confirmSingle = confirmSingle; self.act = act
    }
}

/// Deploy, Log, Open site; the rest under More. Built anew with every redraw of the list, so it does not
/// observe the store itself. Its only stored property is the reference: keep it that way.
struct RowMenuView: View {
    let m: RowMenuModel
    private var item: Item { m.item }
    private var store: Store { m.store }
    private var confirmSingle: Bool { m.confirmSingle }

    /// Again or stop: what the row offers VoiceOver, for the mouse too.
    @ViewBuilder private var attemptMenu: some View {
        if ListKeys.canRetry(item, observer: store.observer) {
            Button(L("Try again", "Nochmal versuchen")) { m.act(.retry, m.item) }
        }
        if ListKeys.canCancel(item) && !store.observer {
            Button(L("Cancel the deploy", "Deploy abbrechen")) { m.store.cancel(m.item) }
        }
    }

    /// "Open in Vercel" / "Open in Render": the project's page at its host, to read and copy the whole log there.
    @ViewBuilder private var hostMenu: some View {
        if let u = item.dashboardURL {
            Button(L("Open in Render", "In Render öffnen")) { SafeLink.open(u) }
        } else if item.platform == .vercel {
            // Vercel's address needs the team's slug; the script knows it, as in the palette.
            Button(L("Open in Vercel", "In Vercel öffnen")) {
                Task {
                    do { _ = try await Tool.run(["open", m.item.id, "--dashboard"], timeout: 30) }
                    catch { m.store.show(Store.Toast(text: Tool.shorten(error.localizedDescription), ok: false)) }
                }
            }
        }
    }

    @ViewBuilder private var copyMenu: some View {
        // One line for a chat or a ticket: name, platform, what waits (names masked in demo mode).
        Button(L("Copy summary", "Zusammenfassung kopieren")) { Pasteboard.copy(DeployConfirm.line(m.item, platform: true)) }
        if let text = ListKeys.errorText(item) {
            Button(L("Copy the error", "Fehler kopieren")) { Pasteboard.copy(text) }
            Button(L("Copy the error as a ticket", "Fehler als Ticket kopieren")) {
                Pasteboard.copy(ContentView.ticket(m.item, error: text, journal: SearchJournal.recent()))
            }
        }
        if let text = Row.waitingCopy(item) {
            Button(L("Copy the waiting commits", "Wartende Commits kopieren")) { Pasteboard.copy(text) }
        }
        Button(L("Copy the name", "Namen kopieren")) { Pasteboard.copy(ListKeys.nameCopy(m.item, demo: Demo.on)) }
        if let link = RowDrag.link(item) {
            Button(L("Copy the link to this project", "Link zu diesem Projekt kopieren")) { Pasteboard.copy(link) }
        }
        if !Demo.on {   // addresses and ids carry real names
            if let l = item.link { Button(L("Copy the site address", "Seiten-Adresse kopieren")) { Pasteboard.copy(l) } }
            if let repo = item.repo { Button(L("Copy the repo address", "Repo-Adresse kopieren")) { Pasteboard.copy(GitHost.web(repo)) } }
            // Vercel's id in the app is the project's name, copied above.
            if item.id != item.name { Button(L("Copy the service ID", "Service-ID kopieren")) { Pasteboard.copy(m.item.id) } }
            if let sha = item.lastSha, !sha.isEmpty, !item.triggered { Button(L("Copy the live commit (SHA)", "Live-Commit (SHA) kopieren")) { Pasteboard.copy(sha) } }
            if let u = item.compareURL { Button(L("Copy the link to the waiting commits", "Link zu den wartenden Commits kopieren")) { Pasteboard.copy(u.absoluteString) } }
            if let a = store.autofixState(item), let u = AgentChips.link(a) { Button(L("Copy the link to the fix", "Link zum Fix kopieren")) { Pasteboard.copy(u.absoluteString) } }
        }
    }

    var body: some View {
        // Rollback needs no newer version, a deploy does.
        let canRollback = item.deployable && !item.state.isActive && !store.observer
        let canDeploy = canRollback && item.releasable
        let caps = store.provider(item.platform)?.caps ?? ProviderCaps()
        LocalCheckoutMenu(repo: item.repo)
        attemptMenu
        if SomethingWrong.offered(item, observer: store.observer) {
            Button(L("Something wrong?", "Stimmt was nicht?")) { m.act(.somethingWrong, m.item) }
        }
        Button(L("Reload this project", "Dieses Projekt neu laden")) { Task { await m.store.reloadOne(m.item) } }
            .disabled(store.loading.contains(item.platform))
        if store.canFixWithClaude(item) {
            Button(L("Fix with Claude", "Mit Claude beheben")) { Task { await m.store.fixWithClaude(m.item) } }
                .disabled(store.autofixBusy(item))
        }
        if item.repo != nil, !store.observer {
            Button(store.scanRun(item)?.running == true ? L("Claude is looking for bugs …", "Claude sucht nach Bugs …")
                                                        : L("Find bugs with Claude", "Mit Claude nach Bugs suchen")) {
                Task { await m.store.scanForBugs(m.item) }
            }
            .disabled(!store.canScan(item))
        }
        if item.repo != nil, store.scan?.tools?.any == true {
            Button(store.checkRun(item)?.running == true ? L("Security check running …", "Sicherheits-Check läuft …")
                                                         : L("Security check", "Sicherheits-Check")) {
                Task { await m.store.securityCheck(m.item) }
            }
            .disabled(!store.canCheck(item))
        }
        if canDeploy {
            // Asks first, like the palette: with no wait set, a slip of the mouse would start a paid build.
            // Settings → Deploy can turn that off for single deploys (both ways at once).
            Button(confirmSingle ? Wording.goLiveEllipsis : Wording.goLive) {
                if m.item.hasNewCommits || m.item.headSha == nil { m.act(m.confirmSingle ? .ask : .deploy, m.item) }
                else { m.act(.unchanged, m.item) }
            }
        }
        if !item.auto, caps.off, !store.observer {
            Button(L("Turn auto-deploy on again", "Auto-Deploy wieder einschalten")) { Task { await m.store.turnOnAutoDeploy(m.item) } }
            Button(L("Allow auto-deploy for 1 hour", "Auto-Deploy 1 Stunde erlauben")) { Task { await m.store.allowAutoDeployForAnHour(m.item) } }
        }
        if let linked = store.linkedRepo(item), !store.observer {
            Button(L("Change or remove the repo link …", "Repo-Verknüpfung ändern oder entfernen …")) { m.act(.linkRepo(linked), m.item) }
        }
        if store.provider(item.platform)?.caps.logs ?? true {   // unknown: offered, as before
            Button(L("Build log …", "Build-Log …")) { m.act(.log, m.item) }
        }
        hostMenu
        if let a = store.autofixState(item), let u = AgentChips.link(a), !Demo.on {
            Button(L("Open the fix on GitHub / claude.ai", "Fix auf GitHub / claude.ai öffnen")) { SafeLink.open(u) }
        }
        if let l = item.link, let u = URL(string: l) {
            Button(L("Open site", "Seite öffnen")) { SafeLink.open(u) }
            // One request, nothing rolled back.
            Button(L("Check the site now", "Seite jetzt prüfen")) { Task { await m.store.checkSiteNow(m.item) } }
        }
        Divider()
        Menu(L("More for this project", "Mehr zu diesem Projekt")) {
            if let repo = item.repo, !Demo.on {
                Button(L("Open the repo on \(GitHost(item).name)", "Repo auf \(GitHost(item).name) öffnen")) {
                    if let u = URL(string: GitHost.web(repo)) { SafeLink.open(u) }
                }
            }
            Menu(L("Copy", "Kopieren")) { copyMenu }
            if item.repo != nil {
                Button(L("Details …", "Details …")) { m.act(.detail, m.item) }
                // The time is chosen in the details ("Deploy later"); this click only opens them.
                if canDeploy { Button(L("Deploy later …", "Später deployen …")) { m.act(.detail, m.item) } }
                Button(L("Open in its own window", "In eigenem Fenster öffnen")) { m.act(.window, m.item) }
            }
            if canRollback {
                if canDeploy && caps.preview {
                    Button(L("Preview deploy (not live)", "Vorschau-Deploy (nicht live)")) { m.act(.preview, m.item) }
                }
                if canDeploy && item.platform == .render {
                    Button(L("Deploy with a cleared build cache", "Mit geleertem Build-Cache deployen") + (confirmSingle ? " …" : "")) {
                        m.act(m.confirmSingle ? .askClearCache : .deployClearCache, m.item)
                    }
                }
                if store.provider(item.platform)?.caps.rollback ?? true {
                    Button(L("Roll back production …", "Live zurückrollen …")) { m.act(.rollback, m.item) }
                }
                if item.lastSha != nil {
                    // `deploys pin`: the live commit is remembered as known good; the rollback question names it.
                    Button(L("Remember the live commit as known good", "Live-Commit als bekannt gut merken")) {
                        Task {
                            let err = await Pins.pinLive(m.item)
                            m.store.show(Store.Toast(text: err ?? Pins.pinnedText(m.item), ok: err == nil))
                        }
                    }
                }
            }
            if let u = item.compareURL {
                let host = GitHost(item).name
                Button(L("Show the waiting commits on \(host)", "Wartende Commits auf \(host) ansehen")) { SafeLink.open(u) }
            }
            Divider()
            Button(store.isPinned(item) ? L("Unpin", "Nicht mehr anheften") : L("Pin to the top", "Oben anheften")) { m.store.togglePin(m.item) }
            RowOrderMenu(store: store, item: item)
            Picker(L("Colour", "Farbe"), selection: Binding(get: { m.store.projectColor(m.item) ?? "" }, set: { m.store.setProjectColor(m.item, $0.isEmpty ? nil : $0) })) {
                Text(L("None", "Keine")).tag("")
                ForEach(Store.projectColorNames, id: \.self) { Text(Row.tagName($0)).tag($0) }
            }
            Button(store.note(item) == nil ? L("Add a note …", "Notiz hinzufügen …") : L("Edit the note …", "Notiz ändern …")) {
                m.act(.note, m.item)
            }
            Button(L("Pages to check after deploy …", "Seiten für die Prüfung nach dem Deploy …")) {
                m.act(.pages, m.item)
            }
            if item.platform == .vercel {
                Button(L("Monthly budget …", "Monatsbudget …")) { m.act(.budget, m.item) }
            }
            Toggle(L("Critical: type the name to go live", "Kritisch: zum Live-Schalten Namen tippen"),
                   isOn: Binding(get: { m.store.isCritical(m.item) }, set: { _ in m.store.toggleCritical(m.item) }))
            Toggle(L("No notifications for this project", "Keine Mitteilungen für dieses Projekt"),
                   isOn: Binding(get: { Notify.isMuted(Store.key(m.item)) }, set: { _ in Notify.toggleMuted(Store.key(m.item)) }))
            Toggle(L("Mute in the menu bar and Dock badge", "In Menüleiste und Dock-Badge stummschalten"),
                   isOn: Binding(get: { m.store.isMenuMuted(m.item) }, set: { _ in m.store.toggleMenuMuted(m.item) }))
            Button(L("Not today", "Heute nicht")) {
                if m.item.selected { m.store.toggle(m.item.platform, m.item.id) }
                m.store.snoozeToday(m.item)
            }
            Button(L("Hide", "Ausblenden")) {
                // A hidden project must not go out with the next deploy.
                if m.item.selected { m.store.toggle(m.item.platform, m.item.id) }
                m.store.hideWithUndo(m.item)
            }
        }
    }
}
