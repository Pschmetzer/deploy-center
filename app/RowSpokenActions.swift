import SwiftUI

extension ContentView {
    /// The row menu's everyday entries as VoiceOver actions; the row itself offers its own buttons (Row.swift).
    @ViewBuilder func spokenRowActions(_ item: Item) -> some View {
        let canDeploy = item.deployable && !item.state.isActive && !store.observer
        let caps = store.provider(item.platform)?.caps ?? ProviderCaps()
        Button(store.isPinned(item) ? L("Unpin", "Nicht mehr anheften") : L("Pin to the top", "Oben anheften")) { store.togglePin(item) }
        Button(L("Hide", "Ausblenden")) {
            // A hidden project must not go out with the next deploy.
            if item.selected { store.toggle(item.platform, item.id) }
            store.hideWithUndo(item)
        }
        Button(store.note(item) == nil ? L("Add a note …", "Notiz hinzufügen …") : L("Edit the note …", "Notiz ändern …")) {
            noteText = store.note(item) ?? ""; noteItem = item
        }
        if canDeploy && caps.preview {
            Button(L("Preview deploy (not live)", "Vorschau-Deploy (nicht live)")) { deployOne(item, preview: true) }
        }
        // Opens the same question as the menu.
        if canDeploy && store.provider(item.platform)?.caps.rollback ?? true {
            Button(L("Roll back production …", "Live zurückrollen …")) { rollbackItem = item }
        }
        if item.link.flatMap(URL.init(string:)) != nil {
            Button(L("Check the site now", "Seite jetzt prüfen")) { Task { await store.checkSiteNow(item) } }
        }
        if !Demo.on, let sha = item.lastSha, !sha.isEmpty, !item.triggered {
            Button(L("Copy the live commit (SHA)", "Live-Commit (SHA) kopieren")) { Pasteboard.copy(sha) }
        }
        if !Demo.on, let repo = item.repo, let u = URL(string: GitHost.web(repo)) {
            Button(L("Open the repo on \(GitHost(item).name)", "Repo auf \(GitHost(item).name) öffnen")) { SafeLink.open(u) }
        }
    }
}
