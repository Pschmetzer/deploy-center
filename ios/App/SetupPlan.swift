// Deploy Center for iPhone — The pure parts of the guided start, the demo tour, the keyboard shortcuts and
// the "Data of this app" page. Foundation only: ios/test.sh checks it.

import Foundation

/// The guided start: connect, test, widgets, notifications. Connecting happens on the welcome page,
/// the other steps in a sheet after the first connection.
enum SetupStep: Int, CaseIterable {
    case connect = 1, test, widgets, notifications
    var next: SetupStep? { SetupStep(rawValue: rawValue + 1) }
    /// The step before, for "Back"; nil on the first.
    var previous: SetupStep? { SetupStep(rawValue: rawValue - 1) }
    /// The step's name, for the heading and the step list.
    var title: String {
        switch self {
        case .connect: return L("Connect an account", "Konto verbinden")
        case .test: return L("Test the connection", "Verbindung testen")
        case .widgets: return L("Add widgets", "Widgets hinzufügen")
        case .notifications: return L("Turn on notifications", "Mitteilungen einschalten")
        }
    }
    static var count: Int { allCases.count }
    /// Set by connecting from the welcome page, cleared when the guide opens: an update never starts the guide
    /// for someone who was connected before.
    static let pendingKey = "setupPending"
    /// The guide opens once an account is there, never in the demo and never over another sheet.
    static func isDue(pending: Bool, hasAccount: Bool, demo: Bool, sheetOpen: Bool) -> Bool {
        pending && hasAccount && !demo && !sheetOpen
    }
}

/// ⌘1 to ⌘4 pick the list's filters in this order.
enum ListShortcut: Int, CaseIterable { case all = 1, waiting, building, failed, vercel, render }

/// Which haptic a confirmed action gets. A rollback feels different from a deploy.
/// `undo`: a deploy taken back in the undo window (a light tap).
enum HapticEvent { case deploy, rollback, undo }

/// The demo tour is left out of screenshot and smoke runs, which pass these arguments to a Debug build.
enum Screenshots {
    static func running(_ arguments: [String]) -> Bool { arguments.contains("-open") || arguments.contains("-settings") }
}
