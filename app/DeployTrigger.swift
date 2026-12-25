// Deploy Center — what in the app started a deploy, kept in the journal line beside the commit and the deploy id.

import Foundation

enum DeployTrigger: String, CaseIterable {
    case click, menubar, palette, shortcut
    /// How long a menu bar, palette or shortcut hand-over names the next start of that project: it may wait in a
    /// sheet first, but a cancelled one must not label a later click.
    static let armedFor: TimeInterval = 120

    var title: String {
        switch self {
        case .click: return L("by click", "per Klick")
        case .menubar: return L("from the menu bar", "aus der Menüleiste")
        case .palette: return L("from the command palette", "aus der Befehlspalette")
        case .shortcut: return L("from Shortcuts", "aus Kurzbefehlen")
        }
    }
}

extension JournalEntry {
    /// The entry with what started it.
    func started(by trigger: String?) -> JournalEntry {
        var e = self
        e.trigger = trigger
        return e
    }
}
