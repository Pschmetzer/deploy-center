// Deploy Center — where Settings opens the first time: beside the main window, not on top of it.

import Foundation

enum SettingsPlacement {
    static let autosaveName = "DeployCenterSettings"
    /// The key AppKit keeps a named window's frame under: with one saved, the person's place wins.
    static var savedKey: String { "NSWindow Frame " + autosaveName }

    /// The new origin (screen coordinates, y upwards): right of `main`, else left of it, tops level
    /// and inside `visible`. Nil when neither side has room; the system's place stays then.
    static func origin(size: CGSize, main: CGRect, visible: CGRect, gap: CGFloat = 12) -> CGPoint? {
        let x: CGFloat
        if main.maxX + gap + size.width <= visible.maxX { x = main.maxX + gap }
        else if main.minX - gap - size.width >= visible.minX { x = main.minX - gap - size.width }
        else { return nil }
        return CGPoint(x: x, y: max(visible.minY, min(main.maxY, visible.maxY) - size.height))
    }
}
