// Deploy Center — the recent cuts of the video editor (VideoEditor.swift) in Spotlight and in the command palette, the
// way projects are there, and the editor's keys for the shortcut sheet.

import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

extension VideoProject {
    /// The folder names the cut; a file that is not called edit_decisions.json adds its own.
    nonisolated static func title(of path: String) -> String {
        let p = path as NSString, folder = (p.deletingLastPathComponent as NSString).lastPathComponent
        let file = (p.lastPathComponent as NSString).deletingPathExtension
        return file == "edit_decisions" ? folder : folder + " – " + file
    }

    static func paletteCommands() -> [PaletteCommand] {
        recent().map { path in
            let name = Demo.mask(title(of: path))
            return PaletteCommand(id: "video|" + path, title: L("Video cut: ", "Videoschnitt: ") + name, detail: nil, symbol: "film",
                                  texts: ["video \(name)", "cut \(name)", "schnitt \(name)"], kind: .video(path))
        }
    }

    private static let spotlightDomain = "videos"
    private static var indexed: [String]?

    /// The path of a Spotlight hit that is a cut.
    nonisolated static func spotlightPath(_ id: String) -> String? { id.hasPrefix("video:") ? String(id.dropFirst(6)) : nil }

    /// Under the same switch as the projects: names only, never in demo mode.
    static func indexRecent() {
        // A bare binary (the tests) has no index of its own.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let list = Spotlight.on && !Demo.on ? recent() : []
        guard list != indexed else { return }
        indexed = list
        let found = list.map { path -> CSSearchableItem in
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = title(of: path); a.contentDescription = L("Video cut", "Videoschnitt") + " · Deploy Center"
            a.keywords = ["video", "Deploy Center"]
            let item = CSSearchableItem(uniqueIdentifier: "video:" + path, domainIdentifier: spotlightDomain, attributeSet: a)
            item.expirationDate = .distantFuture
            return item
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [spotlightDomain]) { _ in if !found.isEmpty { index.indexSearchableItems(found) { _ in } } }
    }

    nonisolated static var shortcuts: ShortcutGroup {
        ShortcutGroup(name: L("Video editor", "Video-Editor"), entries: [
            .init(keys: L("Space", "Leertaste"), title: L("Play or pause", "Abspielen oder anhalten")),
            .init(keys: "← / →", title: L("One picture back or on", "Ein Bild zurück oder vor")),
            .init(keys: L("Home / End", "Pos1 / Ende"), title: L("To the start or the end", "An den Anfang oder ans Ende")),
            .init(keys: "J / K / L", title: L("Play backwards, stop, play forwards", "Rückwärts, Halt, vorwärts abspielen")),
            .init(keys: "M", title: L("Marker at the playhead", "Marker am Abspielkopf")),
            .init(keys: "⌘B", title: L("Split at the playhead", "Am Abspielkopf teilen")),
            .init(keys: "⌘[  /  ⌘]", title: L("Start the cut here, or end it here", "Den Schnitt hier beginnen oder enden lassen")),
            .init(keys: "⌘C / ⌘X / ⌘V", title: L("Copy, cut or paste the selected clip", "Gewählten Clip kopieren, ausschneiden, einsetzen")),
            .init(keys: "⌘D", title: L("Duplicate the selected clip", "Gewählten Clip duplizieren")),
            .init(keys: "⌫", title: L("Delete the selected clip", "Gewählten Clip löschen")),
            .init(keys: "⌘Z / ⇧⌘Z", title: L("Undo and redo", "Widerrufen und wiederholen")),
            .init(keys: "⌘S", title: L("Save", "Sichern")),
        ])
    }
}
