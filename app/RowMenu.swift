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

    /// Again or stop: what the row offers VoiceOver, for the mouse too.
    @ViewBuilder private func attemptMenu(_ item: Item) -> some View {
        if ListKeys.canRetry(item, observer: store.observer) {
            Button(L("Try again", "Nochmal versuchen")) { retryRow(item, ask: confirmSingle) }
        }
        if ListKeys.canCancel(item) && !store.observer {
            Button(L("Cancel the deploy", "Deploy abbrechen")) { store.cancel(item) }
        }
    }

    /// "Open in Vercel" / "Open in Render": the project's page at its host, to read and copy the whole log there.
    @ViewBuilder private func hostMenu(_ item: Item) -> some View {
        if let u = item.dashboardURL {
            Button(L("Open in Render", "In Render öffnen")) { SafeLink.open(u) }
        } else if item.platform == .vercel {
            // Vercel's address needs the team's slug; the script knows it, as in the palette.
            Button(L("Open in Vercel", "In Vercel öffnen")) {
                Task {
                    do { _ = try await Tool.run(["open", item.id, "--dashboard"], timeout: 30) }
                    catch { store.show(Store.Toast(text: Tool.shorten(error.localizedDescription), ok: false)) }
                }
            }
        }
    }

    @ViewBuilder private func copyMenu(_ item: Item) -> some View {
        // One line for a chat or a ticket: name, platform, what waits (names masked in demo mode).
        Button(L("Copy summary", "Zusammenfassung kopieren")) { Pasteboard.copy(DeployConfirm.line(item, platform: true)) }
        if let text = ListKeys.errorText(item) {
            Button(L("Copy the error", "Fehler kopieren")) { Pasteboard.copy(text) }
            Button(L("Copy the error as a ticket", "Fehler als Ticket kopieren")) {
                Pasteboard.copy(Self.ticket(item, error: text, journal: SearchJournal.recent()))
            }
        }
        if let text = Row.waitingCopy(item) {
            Button(L("Copy the waiting commits", "Wartende Commits kopieren")) { Pasteboard.copy(text) }
        }
        Button(L("Copy the name", "Namen kopieren")) { Pasteboard.copy(ListKeys.nameCopy(item, demo: Demo.on)) }
        if let link = RowDrag.link(item) {
            Button(L("Copy the link to this project", "Link zu diesem Projekt kopieren")) { Pasteboard.copy(link) }
        }
        if !Demo.on {   // addresses and ids carry real names
            if let l = item.link { Button(L("Copy the site address", "Seiten-Adresse kopieren")) { Pasteboard.copy(l) } }
            if let repo = item.repo { Button(L("Copy the repo address", "Repo-Adresse kopieren")) { Pasteboard.copy(GitHost.web(repo)) } }
            // Vercel's id in the app is the project's name, copied above.
            if item.id != item.name { Button(L("Copy the service ID", "Service-ID kopieren")) { Pasteboard.copy(item.id) } }
            if let sha = item.lastSha, !sha.isEmpty, !item.triggered { Button(L("Copy the live commit (SHA)", "Live-Commit (SHA) kopieren")) { Pasteboard.copy(sha) } }
            if let u = item.compareURL { Button(L("Copy the link to the waiting commits", "Link zu den wartenden Commits kopieren")) { Pasteboard.copy(u.absoluteString) } }
            if let a = store.autofixState(item), let u = AgentChips.link(a) { Button(L("Copy the link to the fix", "Link zum Fix kopieren")) { Pasteboard.copy(u.absoluteString) } }
        }
    }

    /// Deploy, Log, Open site; the rest under More.
    @ViewBuilder func rowMenu(_ item: Item) -> some View {
        let canDeploy = item.deployable && !item.state.isActive && !store.observer
        let caps = store.provider(item.platform)?.caps ?? ProviderCaps()
        LocalCheckoutMenu(repo: item.repo)
        attemptMenu(item)
        Button(L("Reload this project", "Dieses Projekt neu laden")) { Task { await store.reloadOne(item) } }
            .disabled(store.loading.contains(item.platform))
        if store.canFixWithClaude(item) {
            Button(L("Fix with Claude", "Mit Claude beheben")) { Task { await store.fixWithClaude(item) } }
                .disabled(store.autofixBusy(item))
        }
        if item.repo != nil, !store.observer {
            Button(store.scanRun(item)?.running == true ? L("Claude is looking for bugs …", "Claude sucht nach Bugs …")
                                                        : L("Find bugs with Claude", "Mit Claude nach Bugs suchen")) {
                Task { await store.scanForBugs(item) }
            }
            .disabled(!store.canScan(item))
        }
        if item.repo != nil, store.scan?.tools?.any == true {
            Button(store.checkRun(item)?.running == true ? L("Security check running …", "Sicherheits-Check läuft …")
                                                         : L("Security check", "Sicherheits-Check")) {
                Task { await store.securityCheck(item) }
            }
            .disabled(!store.canCheck(item))
        }
        if canDeploy {
            // Asks first, like the palette: with no wait set, a slip of the mouse would start a paid build.
            // Settings → Deploy can turn that off for single deploys (both ways at once).
            Button(confirmSingle ? Wording.goLiveEllipsis : Wording.goLive) {
                if item.hasNewCommits || item.headSha == nil { if confirmSingle { askDeployItem = item } else { deployOne(item) } }
                else { unchangedItem = item }
            }
        }
        if !item.auto, caps.off, !store.observer {
            Button(L("Turn auto-deploy on again", "Auto-Deploy wieder einschalten")) { Task { await store.turnOnAutoDeploy(item) } }
            Button(L("Allow auto-deploy for 1 hour", "Auto-Deploy 1 Stunde erlauben")) { Task { await store.allowAutoDeployForAnHour(item) } }
        }
        if let linked = store.linkedRepo(item), !store.observer {
            Button(L("Change or remove the repo link …", "Repo-Verknüpfung ändern oder entfernen …")) { linkRepoText = linked; linkRepoError = nil; linkRepoItem = item }
        }
        if store.provider(item.platform)?.caps.logs ?? true {   // unknown: offered, as before
            Button(L("Build log …", "Build-Log …")) { logItem = item }
        }
        hostMenu(item)
        if let a = store.autofixState(item), let u = AgentChips.link(a), !Demo.on {
            Button(L("Open the fix on GitHub / claude.ai", "Fix auf GitHub / claude.ai öffnen")) { SafeLink.open(u) }
        }
        if let l = item.link, let u = URL(string: l) {
            Button(L("Open site", "Seite öffnen")) { SafeLink.open(u) }
            // One request, nothing rolled back.
            Button(L("Check the site now", "Seite jetzt prüfen")) { Task { await store.checkSiteNow(item) } }
        }
        Divider()
        Menu(L("More for this project", "Mehr zu diesem Projekt")) {
            if let repo = item.repo, !Demo.on {
                Button(L("Open the repo on \(GitHost(item).name)", "Repo auf \(GitHost(item).name) öffnen")) {
                    if let u = URL(string: GitHost.web(repo)) { SafeLink.open(u) }
                }
            }
            Menu(L("Copy", "Kopieren")) { copyMenu(item) }
            if item.repo != nil {
                Button(L("Details …", "Details …")) { detailItem = item }
                // The time is chosen in the details ("Deploy later"); this click only opens them.
                if canDeploy { Button(L("Deploy later …", "Später deployen …")) { detailItem = item } }
                Button(L("Open in its own window", "In eigenem Fenster öffnen")) { openWindow(id: "project", value: Store.key(item)) }
            }
            if canDeploy {
                if caps.preview {
                    Button(L("Preview deploy (not live)", "Vorschau-Deploy (nicht live)")) { deployOne(item, preview: true) }
                }
                if item.platform == .render {
                    Button(L("Deploy with a cleared build cache", "Mit geleertem Build-Cache deployen") + (confirmSingle ? " …" : "")) {
                        if confirmSingle { retryJob = Store.Job(item: item, clearCache: true); askDeployItem = item }
                        else { deployOne(item, clearCache: true) }
                    }
                }
                if store.provider(item.platform)?.caps.rollback ?? true {
                    Button(L("Roll back production …", "Live zurückrollen …")) { rollbackItem = item }
                }
                if item.lastSha != nil {
                    // `deploys pin`: the live commit is remembered as known good; the rollback question names it.
                    Button(L("Remember the live commit as known good", "Live-Commit als bekannt gut merken")) {
                        Task {
                            let err = await Pins.pinLive(item)
                            store.show(Store.Toast(text: err ?? Pins.pinnedText(item), ok: err == nil))
                        }
                    }
                }
            }
            if let u = item.compareURL {
                let host = GitHost(item).name
                Button(L("Show the waiting commits on \(host)", "Wartende Commits auf \(host) ansehen")) { SafeLink.open(u) }
            }
            Divider()
            Button(store.isPinned(item) ? L("Unpin", "Nicht mehr anheften") : L("Pin to the top", "Oben anheften")) { store.togglePin(item) }
            RowOrderMenu(store: store, item: item)
            Picker(L("Colour", "Farbe"), selection: Binding(get: { store.projectColor(item) ?? "" }, set: { store.setProjectColor(item, $0.isEmpty ? nil : $0) })) {
                Text(L("None", "Keine")).tag("")
                ForEach(Store.projectColorNames, id: \.self) { Text(Row.tagName($0)).tag($0) }
            }
            Button(store.note(item) == nil ? L("Add a note …", "Notiz hinzufügen …") : L("Edit the note …", "Notiz ändern …")) {
                noteText = store.note(item) ?? ""; noteItem = item
            }
            Button(L("Pages to check after deploy …", "Seiten für die Prüfung nach dem Deploy …")) {
                pathText = store.healthPath(item); siteText = store.siteText(item); pathItem = item
            }
            if item.platform == .vercel {
                Button(L("Monthly budget …", "Monatsbudget …")) {
                    budgetText = ListKeys.budgetDraft(store.projectBudget(item)); budgetItem = item
                }
            }
            Toggle(L("Critical: type the name to go live", "Kritisch: zum Live-Schalten Namen tippen"),
                   isOn: Binding(get: { store.isCritical(item) }, set: { _ in store.toggleCritical(item) }))
            Toggle(L("No notifications for this project", "Keine Mitteilungen für dieses Projekt"),
                   isOn: Binding(get: { Notify.isMuted(Store.key(item)) }, set: { _ in Notify.toggleMuted(Store.key(item)) }))
            Toggle(L("Notify about failures only", "Nur bei Fehlern melden"),
                   isOn: Binding(get: { Notify.isFailuresOnly(Store.key(item)) }, set: { _ in Notify.toggleFailuresOnly(Store.key(item)) }))
            if let end = Notify.mutedUntil(Store.key(item)) {
                Button(L("End the mute (until \(end.formatted(date: .abbreviated, time: .shortened)))",
                         "Stumm beenden (bis \(end.formatted(date: .abbreviated, time: .shortened)))")) { Notify.mute(Store.key(item), days: nil) }
            } else {
                Menu(L("No notifications for …", "Keine Mitteilungen für …")) {
                    Button(L("1 day", "1 Tag")) { Notify.mute(Store.key(item), days: 1) }
                    Button(L("1 week", "1 Woche")) { Notify.mute(Store.key(item), days: 7) }
                    Button(L("30 days", "30 Tage")) { Notify.mute(Store.key(item), days: 30) }
                }
            }
            Toggle(L("Mute in the menu bar and Dock badge", "In Menüleiste und Dock-Badge stummschalten"),
                   isOn: Binding(get: { store.isMenuMuted(item) }, set: { _ in store.toggleMenuMuted(item) }))
            Button(L("Not today", "Heute nicht")) {
                if item.selected { store.toggle(item.platform, item.id) }
                store.snoozeToday(item)
            }
            Button(L("Hide", "Ausblenden")) {
                // A hidden project must not go out with the next deploy.
                if item.selected { store.toggle(item.platform, item.id) }
                store.hideWithUndo(item)
            }
        }
    }
}
