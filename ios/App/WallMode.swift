// Deploy Center for iPhone — A team iPad on the wall (IDEEN-74 Q 1128-1130): in Guided Access or Single App Mode the app
// offers once to keep the screen on. The rule is here (Foundation only, tested on Linux); WallModeView.swift shows it.

import Foundation

enum GuidedAccessHint {
    /// On: the screen stays on while the app is in front (UIApplication.isIdleTimerDisabled). Off by default.
    static let wallKey = "wallMode"
    /// The offer was answered ("Not now" or turned on): it does not come again.
    static let dismissedKey = "wallModeOffered"

    static func offer(guidedAccess: Bool, wallMode: Bool, dismissed: Bool) -> Bool { guidedAccess && !wallMode && !dismissed }

    /// The screen stays on only while the app is in front, the wall display is on and the app is not locked.
    static func keepAwake(wallMode: Bool, active: Bool, locked: Bool) -> Bool { wallMode && active && !locked }
}
