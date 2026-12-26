import SwiftUI

extension ContentView {
    /// The row menu's everyday entries as VoiceOver actions; the row itself offers its own buttons (Row.swift).
    /// Static, so the buttons' closures hold the small model and not a copy of ContentView each.
    @ViewBuilder static func spokenRowActions(_ m: RowMenuModel) -> some View {
        let item = m.item, store = m.store
        // Rollback needs no newer version, a deploy does.
        let canRollback = item.deployable && !item.state.isActive && !store.observer
        let canDeploy = canRollback && item.releasable
        let caps = store.provider(item.platform)?.caps ?? ProviderCaps()
        Button(store.isPinned(item) ? L("Unpin", "Nicht mehr anheften") : L("Pin to the top", "Oben anheften")) { m.store.togglePin(m.item) }
        Button(L("Hide", "Ausblenden")) {
            // A hidden project must not go out with the next deploy.
            if m.item.selected { m.store.toggle(m.item.platform, m.item.id) }
            m.store.hideWithUndo(m.item)
        }
        Button(store.note(item) == nil ? L("Add a note …", "Notiz hinzufügen …") : L("Edit the note …", "Notiz ändern …")) {
            m.act(.note, m.item)
        }
        if canDeploy && caps.preview {
            Button(L("Preview deploy (not live)", "Vorschau-Deploy (nicht live)")) { m.act(.preview, m.item) }
        }
        // Opens the same question as the menu.
        if canRollback && store.provider(item.platform)?.caps.rollback ?? true {
            Button(L("Roll back production …", "Live zurückrollen …")) { m.act(.rollback, m.item) }
        }
        if item.link.flatMap(URL.init(string:)) != nil {
            Button(L("Check the site now", "Seite jetzt prüfen")) { Task { await m.store.checkSiteNow(m.item) } }
        }
        if !Demo.on, let sha = item.lastSha, !sha.isEmpty, !item.triggered {
            Button(L("Copy the live commit (SHA)", "Live-Commit (SHA) kopieren")) { Pasteboard.copy(sha) }
        }
        if !Demo.on, let repo = item.repo, let u = URL(string: GitHost.web(repo)) {
            Button(L("Open the repo on \(GitHost(item).name)", "Repo auf \(GitHost(item).name) öffnen")) { SafeLink.open(u) }
        }
    }
}
