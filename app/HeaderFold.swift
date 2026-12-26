// Deploy Center — The header's tools in a narrow window: "Changed only", the sort order and the
// saved searches fold into one "More" menu instead of being cut off (IDEEN-17 7).

import Foundation

enum HeaderFold {
    /// The "Changed only" toggle's title, the same in the header and in the folded menu.
    /// No count: the tab badge, the Waiting chip and the summary line say it already.
    static var changedOnlyTitle: String { L("Changed only", "Nur mit Änderungen") }

    /// The title of the header's menu of windows, with what waits in them.
    static func windowsTitle(waiting: Int) -> String { L("Windows", "Fenster") + (waiting > 0 ? " (\(waiting))" : "") }
    static func listTitle(_ open: Int) -> String { open == 0 ? L("Your list", "Deine Liste") : L("Your list: \(open)", "Deine Liste: \(open)") }
    static func loginsTitle(_ missing: Int) -> String {
        missing == 0 ? L("Logins", "Anmeldungen") : L("Logins: \(missing) missing", "Anmeldungen: \(missing) fehlen")
    }

    /// The folded menu's tooltip, naming what is on: a filter hidden in a menu must not be forgotten.
    static func moreHelp(onlyChanged: Bool) -> String {
        let base = L("More: changed only, sort, saved searches (the window is too narrow for the buttons)",
                     "Mehr: nur mit Änderungen, Sortierung, gespeicherte Suchen (das Fenster ist zu schmal für die Knöpfe)")
        return onlyChanged ? base + "\n" + L("\"Changed only\" is on.", "„Nur mit Änderungen“ ist an.") : base
    }
}
