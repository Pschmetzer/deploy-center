import Foundation

/// Pure rules for the main window's top bar: what is shown only when it matters (no UI here).
enum HeaderRules {
    /// The disk pill shows only when space gets short (under 50 GB), the level is not ok, or something is going on.
    static func diskPillVisible(freeGB: Double?, ok: Bool, busy: Bool) -> Bool {
        if busy || !ok { return true }
        guard let g = freeGB else { return true }   // unknown: show it, a silent gap would hide a problem
        return g < 50
    }

    /// "Awake" shows only when the Mac is kept awake (a deviation from macOS); the menu bar item stays for starting it.
    static func awakePillVisible(on: Bool) -> Bool { on }

    enum StampAge { case fresh, aging, old }
    /// The "as of" time: yellow after 5 minutes, red after twice the refresh interval (whichever is later).
    static func stampAge(minutes age: Int, refreshMinutes: Int) -> StampAge {
        if refreshMinutes > 0 && age > 2 * refreshMinutes && age > 5 { return .old }
        return age > 5 ? .aging : .fresh
    }
}
