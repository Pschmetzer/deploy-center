// Deploy Center — How busy the Mac is, for the iPhone: the load guard's level and the checks that wait. The Mac puts it
// into the autopilot item it already hands to the paired iPhone (iCloud Keychain); the iPhone app passes it to its widget.
// Two values and a time, no names. Foundation only.

import Foundation

extension DeploySnapshot {
    struct MacState: Codable, Equatable {
        /// "green", "yellow" or "red"; another word (a newer Mac) shows as unknown.
        let level: String
        /// Heavy checks waiting at the gate; nil when not known, never 0 then.
        var waitingChecks: Int? = nil
        /// When the Mac sent it. Set on the iPhone, from the time of the item.
        var at: Date? = nil

        /// The state with the time of the item it came in.
        func sent(_ date: Date) -> MacState { var m = self; m.at = date; return m }

        /// The Mac sends unchanged values again after an hour: a quarter more, and it is no longer "now".
        static let goodFor: TimeInterval = 75 * 60
        func fresh(at now: Date) -> Bool {
            guard let at else { return false }
            let age = now.timeIntervalSince(at)
            return age < Self.goodFor && age > -300
        }
        /// The moment it stops being "now", for a widget entry of its own.
        var ends: Date? { at?.addingTimeInterval(Self.goodFor) }

        /// The level when it is known and fresh, else nil.
        func levelNow(_ now: Date) -> String? {
            fresh(at: now) && ["green", "yellow", "red"].contains(level) ? level : nil
        }
        /// The same shapes as in the Mac's menu bar: circle, triangle, square; a ring when nothing is known.
        func symbol(_ now: Date) -> String {
            switch levelNow(now) { case "green"?: "circle.fill"; case "yellow"?: "triangle.fill"; case "red"?: "square.fill"; default: "circle" }
        }
        /// "Mac is red", "Mac not heard from".
        func levelText(_ w: Words, now: Date) -> String {
            switch levelNow(now) {
            case "green"?: w("Mac is green", "Mac ist grün")
            case "yellow"?: w("Mac is yellow", "Mac ist gelb")
            case "red"?: w("Mac is red", "Mac ist rot")
            default: fresh(at: now) ? w("Mac load unknown", "Mac-Last unbekannt") : w("Mac not heard from", "Mac meldet sich nicht")
            }
        }
        /// "4 checks waiting"; nil when none waits, it is not known or the state is old.
        func waiting(_ w: Words, now: Date) -> String? {
            guard fresh(at: now), let n = waitingChecks, n > 0 else { return nil }
            return n == 1 ? w("1 check waiting", "1 Check wartet") : w("\(n) checks waiting", "\(n) Checks warten")
        }
        /// "Mac is red, 4 checks waiting"
        func line(_ w: Words, now: Date) -> String {
            levelText(w, now: now) + (waiting(w, now: now).map { ", " + $0 } ?? "")
        }
        /// "5 min ago", "2 h ago"; nil without a time.
        func age(_ w: Words, now: Date) -> String? {
            guard let at else { return nil }
            let m = max(0, Int(now.timeIntervalSince(at) / 60))
            if m < 1 { return w("just now", "gerade eben") }
            if m < 60 { return w("\(m) min ago", "vor \(m) Min.") }
            return m < 2880 ? w("\(m / 60) h ago", "vor \(m / 60) Std.") : w("\(m / 1440) days ago", "vor \(m / 1440) Tagen")
        }
    }
}
