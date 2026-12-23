// Deploy Center — session automation in the menu: "Start day" (sign-ins, failed builds, fix pull requests), the Claude
// account with the most room, and the waiting sessions (archive the done ones, nudge the others). Each item runs a
// command of the CLI (`deploys start-day`, `best-account`, `waiting-sessions`). Reading is free; archiving and nudging
// ask first and run with --yes only after the click. Nothing here deploys, builds or merges.

import AppKit
import SwiftUI

@MainActor
enum SessionFlow {
    /// Runs a read command and shows its text in a window.
    static func show(_ title: String, _ args: [String]) async {
        let text: String
        do { text = String(decoding: try await Tool.run(args, timeout: 90), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        catch { text = (error as? ToolError)?.message ?? error.localizedDescription }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = Demo.mask(text.isEmpty ? L("Nothing to report.", "Nichts zu melden.") : text)
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// Asks, then runs the command with --yes. The safe answer is the default (Return).
    static func confirmAndRun(_ question: String, detail: String, _ args: [String]) async {
        let a = NSAlert()
        a.messageText = question
        a.informativeText = detail
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Do it", "Ausführen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        await show(question, args + ["--yes"])
    }
}

struct SessionFlowMenuSection: View {
    var body: some View {
        Menu(L("Session automation", "Sitzungs-Automatik")) {
            Button(L("Start day: sign-ins and failed builds …", "Tag starten: Anmeldungen und fehlgeschlagene Builds …")) {
                Task { await SessionFlow.show(L("Start day", "Tag starten"), ["start-day"]) }
            }
            Button(L("Claude account with the most room …", "Claude-Konto mit den meisten Reserven …")) {
                Task { await SessionFlow.show(L("Account with the most room", "Konto mit den meisten Reserven"), ["best-account"]) }
            }
            Divider()
            Button(L("Sessions waiting for you …", "Sitzungen, die auf dich warten …")) {
                Task { await SessionFlow.show(L("Waiting sessions", "Wartende Sitzungen"), ["waiting-sessions"]) }
            }
            Button(L("Archive waiting sessions whose PR is done …", "Wartende Sitzungen mit erledigtem PR archivieren …")) {
                Task {
                    await SessionFlow.confirmAndRun(L("Queue them for archiving?", "Zum Archivieren vormerken?"),
                        detail: L("Only sessions whose pull requests are all merged or closed. No branch or pull request is touched; the Claude app archives them.",
                                  "Nur Sitzungen, deren Pull Requests alle gemergt oder geschlossen sind. Kein Branch und kein PR wird angefasst; die Claude-App archiviert."),
                        ["waiting-sessions", "--archive"])
                }
            }
            Button(L("Queue “continue” for the other waiting sessions …", "„weiter“ für die übrigen wartenden Sitzungen vormerken …")) {
                Task {
                    await SessionFlow.confirmAndRun(L("Queue “continue”?", "„weiter“ vormerken?"),
                        detail: L("One message per session (at most every 6 hours). A waiting session reads it only once you type something in its terminal. Permission questions are never answered.",
                                  "Eine Nachricht je Sitzung (höchstens alle 6 Stunden). Eine wartende Sitzung liest sie erst, wenn du in ihrem Terminal etwas eingibst. Rückfragen zu Berechtigungen werden nie beantwortet."),
                        ["waiting-sessions", "--nudge"])
                }
            }
        }
    }
}
