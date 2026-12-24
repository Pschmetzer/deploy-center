// Deploy Center — One compact line for "how is it going?": the Mac's light, the Claude limit, Claude Code sessions that
// wait on you and failed builds. The menu bar shows it and the "How is it going?" shortcut reads it out. Display only:
// it reads what the app already has and starts nothing.

import Foundation
import SwiftUI

struct StateSummary: Equatable {
    var mac: String?            // "green" | "yellow" | "red"; nil = not known
    var claudePercent: Int?     // the active account's week, whole percent
    var claudeFull: Bool = false
    var claudeResetsAt: Date?
    var waiting: Int = 0        // Claude Code sessions that wait on you or ask
    var stuck: Int = 0
    var failedBuilds: Int = 0
    /// Set when a list could not be read (Store.failureDoubt): "no red builds" is then not known.
    var unread: String?

    /// What needs a look first, for the click: red builds, then a red Mac, a full Claude account, waiting sessions.
    enum Problem { case builds, mac, claude, sessions }
    var firstProblem: Problem? {
        if failedBuilds > 0 { return .builds }
        if mac == "red" { return .mac }
        if claudeFull { return .claude }
        if waiting + stuck > 0 { return .sessions }
        return nil
    }

    var macWord: String {
        switch mac { case "green": L("Mac green", "Mac grün"); case "yellow": L("Mac yellow", "Mac gelb"); case "red": L("Mac red", "Mac rot"); default: L("Mac ?", "Mac ?") }
    }
    var macDot: String { switch mac { case "green": "🟢"; case "yellow": "🟡"; case "red": "🔴"; default: "⚪️" } }
    var claudeWord: String {
        if claudeFull { return L("Claude full", "Claude voll") }
        return claudePercent.map { "Claude \($0) %" } ?? "Claude –"
    }

    /// "🟡 Mac yellow · Claude 62 % · 3 sessions waiting · 2 red builds"
    var line: String {
        [macDot + " " + macWord, claudeWord,
         L(waiting == 1 ? "1 session waiting" : "\(waiting) sessions waiting", waiting == 1 ? "1 Sitzung wartet" : "\(waiting) Sitzungen warten"),
         stuck > 0 ? L("\(stuck) stuck", stuck == 1 ? "1 hängt" : "\(stuck) hängen") : nil,
         failedBuilds == 0 && unread != nil ? L("red builds ?", "rote Builds ?")
            : L(failedBuilds == 1 ? "1 red build" : "\(failedBuilds) red builds", failedBuilds == 1 ? "1 roter Build" : "\(failedBuilds) rote Builds")]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// A sentence to read aloud.
    var spoken: String {
        var parts: [String] = [mac == nil ? L("The Mac's load is not known.", "Die Last des Macs ist nicht bekannt.")
                                          : L("\(macWord).", "\(macWord).")]
        if claudeFull {
            let r = claudeResetsAt.map { d in L("back \(uiTime(d))", "wieder ab \(uiTime(d))") }
            parts.append(L("Claude is at its limit", "Claude ist am Limit") + (r.map { ", " + $0 } ?? "") + ".")
        } else if let p = claudePercent {
            parts.append(L("Claude week \(p) percent.", "Claude-Woche \(p) Prozent."))
        }
        parts.append(waiting == 0 ? L("No session waits on you.", "Keine Sitzung wartet auf dich.")
                                  : L(waiting == 1 ? "1 session waits on you." : "\(waiting) sessions wait on you.",
                                      waiting == 1 ? "1 Sitzung wartet auf dich." : "\(waiting) Sitzungen warten auf dich."))
        if stuck > 0 { parts.append(L("\(stuck) hang.", "\(stuck) hängen.")) }
        if failedBuilds > 0 {
            parts.append(L(failedBuilds == 1 ? "1 red build." : "\(failedBuilds) red builds.",
                           failedBuilds == 1 ? "1 roter Build." : "\(failedBuilds) rote Builds."))
        } else if unread == nil { parts.append(L("No red builds.", "Keine roten Builds.")) }
        if let unread { parts.append(unread + ".") }
        return parts.joined(separator: " ")
    }

    @MainActor static func current(failedBuilds: Int, unread: String? = nil) -> StateSummary {
        var s = StateSummary()
        s.failedBuilds = failedBuilds
        s.unread = unread
        s.mac = PerfMonitor.shared.level?.rawValue
        let c = SessionControlStore.shared
        if c.loaded && c.failed == nil {
            let n = SessionControlText.widgetCounts(c.sessions)
            s.waiting = n.waiting + n.asking; s.stuck = n.stuck
        }
        if let accounts = ClaudeStateWatch.shared.plan?.accounts {
            let a = accounts.first(where: \.active) ?? accounts.first
            s.claudePercent = a?.week.map { Int(($0 * 100).rounded()) }
            s.claudeFull = a.map { !$0.ready && ($0.week ?? 1) >= 1 } ?? false
            s.claudeResetsAt = a?.resetsAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        }
        return s
    }
}

/// The first line of the menu bar menu. A click shows the first problem; nothing is changed.
struct MenuStateLine: View {
    @ObservedObject var store: Store
    let failedRows: [Item]
    let openMain: () -> Void
    @ObservedObject private var perf = PerfMonitor.shared
    @ObservedObject private var claude = ClaudeStateWatch.shared
    @ObservedObject private var control = SessionControlStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = StateSummary.current(failedBuilds: failedRows.count, unread: store.failureDoubt())
        Button(s.line) {
            switch s.firstProblem {
            case .builds?: if let i = failedRows.first { store.show(i) } else { openMain() }
            case .mac?: openWindow(id: "clean"); NSApp.activate(ignoringOtherApps: true)
            case .claude?: store.openSettings(.claude)
            case .sessions?: openWindow(id: "control"); NSApp.activate(ignoringOtherApps: true)
            case nil: openMain()
            }
        }
    }
}
