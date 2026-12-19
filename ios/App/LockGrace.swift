// Deploy Center for iPhone — How long the app may be away before "Lock the app" asks again. Pure: ios/test.sh checks it.

import Foundation

enum LockGrace {
    static let key = "lockGraceMinutes"
    static let choices = [0, 1, 5, 15]
    /// A value that is not one of the choices counts as "immediately".
    static var minutes: Int { let m = UserDefaults.standard.integer(forKey: key); return choices.contains(m) ? m : 0 }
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
    static var seconds: Int { let m = UserDefaults.standard.integer(forKey: key); return choices.contains(m) ? m : 0 }
    /// The polling steps for a wait of `seconds`: a step every quarter second.
    static func steps(_ seconds: Int) -> Int { max(seconds, 0) * 4 }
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
