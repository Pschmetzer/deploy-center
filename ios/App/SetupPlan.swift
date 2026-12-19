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

/// The ids of QR codes taken on this iPhone (the last 20): a code works once.
enum UsedCodes {
    static let key = "usedQRCodes"
    static let keep = 20
    static func isUsed(_ id: String?, _ d: UserDefaults = .standard) -> Bool {
        guard let id, !id.isEmpty else { return false }
        return (d.stringArray(forKey: key) ?? []).contains(id)
    }
    static func mark(_ id: String?, _ d: UserDefaults = .standard) {
        guard let id, !id.isEmpty else { return }
        var ids = d.stringArray(forKey: key) ?? []
        if !ids.contains(id) { ids.append(id) }
        d.set(Array(ids.suffix(keep)), forKey: key)
    }
}

/// What a code from the Mac (or the iCloud link) holds, in words: never the keys.
enum LinkWords {
    struct Item: Equatable { let name: String; let given: Bool }
    static func items(_ k: LinkedKeys) -> [Item] {
        [Item(name: k.vercelTeam.isEmpty || k.vercel.isEmpty ? "Vercel" : L("Vercel (with team)", "Vercel (mit Team)"), given: !k.vercel.isEmpty),
         Item(name: "Render", given: !k.render.isEmpty),
         Item(name: "GitHub", given: !k.github.isEmpty)]
    }
    /// "Vercel, Render and GitHub – from the Mac, 14:05".
    static func describe(_ k: LinkedKeys) -> String {
        let names = items(k).filter(\.given).map(\.name)
        let f = ListFormatter(); f.locale = appLocale
        let list = f.string(from: names) ?? names.joined(separator: ", ")
        let time = k.updated.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        return L("\(list) – from the Mac, \(time)", "\(list) – vom Mac, \(time)")
    }
    /// "Vercel, Render (no GitHub)": which hosts the Mac hands over, and the gaps.
    static func hosts(_ k: LinkedKeys) -> String {
        let all = items(k).map { Item(name: $0.name == "Render" || $0.name == "GitHub" ? $0.name : "Vercel", given: $0.given) }
        let given = all.filter(\.given).map(\.name), missing = all.filter { !$0.given }.map(\.name)
        if given.isEmpty { return L("No keys", "Keine Schlüssel") }
        let f = ListFormatter(); f.locale = appLocale
        let gap = f.string(from: missing) ?? missing.joined(separator: ", ")
        return given.joined(separator: ", ") + (missing.isEmpty ? "" : L(" (no \(gap))", " (kein \(gap))"))
    }
    /// Keys from the Mac older than this are worth syncing again.
    static let staleDays = 30
    static func stale(_ updated: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(updated) > Double(staleDays) * 86_400 }
}

/// The connect sheet looks for the Mac's keys every 5 seconds, for 10 minutes at most; after 2 minutes it shows a checklist.
enum LinkPolling {
    static let every: TimeInterval = 5
    static let giveUpAfter: TimeInterval = 600
    static let helpAfter: TimeInterval = 120
    static func goOn(since start: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(start) < giveUpAfter }
    static func showHelp(since start: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(start) >= helpAfter }
}
