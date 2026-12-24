// Deploy Center for iPhone — How long the app may be away before "Lock the app" asks again. Pure: ios/test.sh checks it.

import Foundation

enum LockGrace {
    static let key = "lockGraceMinutes"
    static let choices = [0, 1, 5, 15]
    /// A value that is not one of the choices counts as "immediately".
    /// The MDM's maxLockGraceMinutes shortens it (IDEEN-74 E383), read straight from the managed dictionary.
    static var minutes: Int {
        let d = UserDefaults.standard, m = d.integer(forKey: key), own = choices.contains(m) ? m : 0
        guard let max = d.dictionary(forKey: "com.apple.configuration.managed")?["maxLockGraceMinutes"] as? Int, max >= 0 else { return own }
        return min(own, max)
    }
    /// A clock set back (negative time away) locks too.
    static func expired(since: Date, now: Date, minutes: Int) -> Bool {
        let away = now.timeIntervalSince(since)
        return away < 0 || away >= Double(minutes * 60)
    }
}

/// A short wait after the confirmation, before a deploy really starts, with an "Undo" (IDEEN-72 C61). Off by default.
enum UndoWindow {
    static let key = "undoSeconds"
    static let choices = [0, 5, 10]
    /// The person's choice, or the MDM's undoWindowMinSeconds when that is longer.
    static var seconds: Int { let m = UserDefaults.standard.integer(forKey: key); return ManagedConfig.current.undoSeconds(user: choices.contains(m) ? m : 0) }
    /// The polling steps for a wait of `seconds`: a step every quarter second. With VoiceOver or Switch Control the
    /// "Undo" takes longer to reach, so an open window lasts at least 15 s.
    static func steps(_ seconds: Int, assistive: Bool = false) -> Int { seconds > 0 ? (assistive ? max(seconds, 15) : seconds) * 4 : 0 }
}

/// The lock rule of each account (ideas 74 A32): a company account can ask for Face ID every time while a personal one
/// keeps its grace. With "All" accounts shown, the strictest rule of the accounts on screen wins.
enum AccountLock {
    struct Rule: Equatable {
        var always: Bool = false          // Face ID on every open
        var graceMinutes: Int = 15
        var biometricsOnly: Bool = false  // no device passcode
    }

    static func strictest(_ rules: [Rule]) -> Rule {
        guard let first = rules.first else { return Rule() }
        return rules.dropFirst().reduce(first) { a, b in
            Rule(always: a.always || b.always, graceMinutes: min(a.graceMinutes, b.graceMinutes), biometricsOnly: a.biometricsOnly || b.biometricsOnly)
        }
    }

    /// The rule for a company account: always, no grace, unless the MDM says otherwise.
    static func company(managedGrace: Int?) -> Rule { Rule(always: managedGrace == nil, graceMinutes: managedGrace ?? 0, biometricsOnly: false) }

    /// Whether the app asks again after being away since <since>.
    static func asks(_ r: Rule, since: Date, now: Date) -> Bool {
        r.always || LockGrace.expired(since: since, now: now, minutes: r.graceMinutes)
    }
}

/// How long a note (not an error: that stays until closed) stays on screen (IDEEN-74 ui 1613, 1614, 1621).
enum ToastTiming {
    /// 5 s and 1 s more per 20 characters, at most 12 s; with Switch Control 20 s; with VoiceOver 30 s.
    static func seconds(characters: Int, slow: Bool = false, voiceOver: Bool = false) -> Double {
        if voiceOver { return 30 }
        if slow { return 20 }
        return Double(min(12, 5 + max(characters, 0) / 20))
    }
}
