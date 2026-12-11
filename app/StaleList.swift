// Deploy Center — When a list could not be loaded: its last state stays, grey, with how old it is
// ("as of 12 min ago") and "Reload" (IDEEN-17 12).

import Foundation

enum StaleList {
    /// A row is shown from an older load: its platform's last load failed and an earlier list is there.
    static func greyed(_ p: Platform, failed: Set<Platform>, loadedAt: [Platform: Date]) -> Bool {
        failed.contains(p) && loadedAt[p] != nil
    }

    /// How old the list on screen is, in words.
    static func age(_ shown: Date, now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(shown) / 60))
        if m < 1 { return L("less than a minute ago", "vor weniger als einer Minute") }
        if m < 120 { return L("\(m) min ago", "vor \(m) Min") }
        let h = m / 60
        if h < 48 { return L("\(h) h ago", "vor \(h) Std") }
        return L("\(h / 24) days ago", "vor \(h / 24) Tagen")
    }

    /// "as of 12 min ago (09:02)"
    static func asOf(_ shown: Date, now: Date) -> String {
        L("as of ", "Stand von ") + age(shown, now: now) + " (" + uiTime(shown) + ")"
    }
}
