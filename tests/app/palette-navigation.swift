// Settings tabs and ⇧↩ in the command palette (CommandPalette.swift).
import Foundation

@MainActor
func suite_palette_navigation() {
    let ids = PaletteCommands.all(Store()).map(\.id)
    expect("palette: every settings tab", SettingsTab.allCases.allSatisfy { ids.contains("settings." + $0.rawValue) }, true)
    expect("palette: reload shows its shortcut", PaletteCommands.all(Store()).first { $0.id == "action.reload" }?.shortcut ?? "", "⌘R")
    let item = Item(id: "shop", name: "shop", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    let key = Store.key(item)
    let deploy = PaletteCommand(id: "deploy|" + key, title: "deploy shop", detail: nil, symbol: "paperplane", texts: [], kind: .project(.deploy, item))
    let preview = PaletteCommand(id: "preview|" + key, title: "preview deploy shop", detail: nil, symbol: "eye", texts: [], kind: .project(.preview, item))
    expect("palette: ⇧↩ on deploy is its preview", PaletteCommands.previewTwin(of: deploy, in: [deploy, preview])?.id ?? "", preview.id)
    expect("palette: no preview offered, nothing", PaletteCommands.previewTwin(of: deploy, in: [deploy]) == nil, true)
    expect("palette: ⇧↩ only on a deploy line", PaletteCommands.previewTwin(of: preview, in: [deploy, preview]) == nil, true)
}
