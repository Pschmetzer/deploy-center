// Deploy Center for iPhone — A guard of an unlocked app: the lock after a time without a touch (a phone left on the
// desk). Pure logic; the views hand in the times. Failed Face ID tries pause deploys through AuthLockout (Guards.swift).

import Foundation

enum SessionGuard {
    /// Minutes without a touch before the lock comes back, while the app is in front. 0: off.
    static let idleKey = "idleLockMinutes"
    static let idleChoices = [0, 2, 5, 10]
    static let idleStandard = 5

    /// Whether the lock is due: <minutes> without a touch since <lastTouch>. The MDM's maxLockGraceMinutes, when shorter
    /// and not 0, shortens it (a company that wants the lock after one minute also wants it on an idle phone).
    static func idleLocked(lastTouch: Date, now: Date, minutes: Int, managedMax: Int? = nil) -> Bool {
        var m = minutes
        if let x = managedMax, x > 0 { m = m == 0 ? x : min(m, x) }
        guard m > 0 else { return false }
        return now.timeIntervalSince(lastTouch) >= Double(m) * 60
    }
}

/// The file protection of the app's caches (the list, build logs): readable after the first unlock, so the background
/// check can read and write them; with strict key protection on (no background check then) only while the phone is
/// unlocked (IDEEN-74 F458). The widget's snapshot in the App Group stays readable after the first unlock: widgets
/// draw on the lock screen.
enum FileProtect {
    #if os(iOS)
    static func option(strict: Bool = UserDefaults.standard.bool(forKey: "strictKeys")) -> Data.WritingOptions {
        strict ? .completeFileProtection : .completeFileProtectionUntilFirstUserAuthentication
    }
    #endif
}
