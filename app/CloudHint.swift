// Deploy Center — a hint under the Mac load light: when the Mac is busy or overloaded, "better run new work in the
// cloud". Only a line of text; nothing is stopped, blocked or limited by it.

import Foundation

enum CloudHint {
    /// The line for a level, or nil when the Mac has room. Pure.
    static func line(level: PerfLevel?, claudeSessions: Int) -> String? {
        guard let level, level != .green else { return nil }
        let n = claudeSessions
        switch level {
        case .yellow:
            return L("The Mac is busy: better start new sessions in the cloud.", "Der Mac ist ausgelastet: neue Sitzungen lieber in der Cloud starten.")
        case .red:
            let many = n > 0 ? L(" \(n) Claude Code sessions are running here.", " Hier laufen \(n) Claude-Code-Sitzungen.") : ""
            return L("The Mac is overloaded: run new work in the cloud.", "Der Mac ist überlastet: neue Arbeit in der Cloud laufen lassen.") + many
        case .green:
            return nil
        }
    }
}
