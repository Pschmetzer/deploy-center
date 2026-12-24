// Deploy Center for iPhone — The undo window before a deploy starts (IDEEN-72 C61). Starts nothing itself.

import SwiftUI
import UIKit

extension PhoneStore {
    /// False when the person took the deploy back during the wait; true at once when the window is off.
    /// The window also ends without a start when the app locks or goes to the background: nobody could still take it back.
    func waitOutUndo(_ p: PhoneProject) async -> Bool {
        guard UndoWindow.seconds > 0 else { return true }
        // A list, not one key: "Deploy all" and two quick deploys wait side by side, and none pushes another out.
        undoKeys.append(p.key)
        let steps = UndoWindow.steps(UndoWindow.seconds, assistive: UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning)
        undoUntil = Date().addingTimeInterval(Double(steps) / 4)
        Haptics.prepare(.undo)
        for _ in 0..<steps where undoKeys.contains(p.key) && !locked {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if locked { undoKeys.removeAll { $0 == p.key } }
        guard undoKeys.contains(p.key) else {
            Haptics.play(.undo)
            say(L("Deploy of \(p.shownName) cancelled. Nothing was started.", "Deploy von \(p.shownName) abgebrochen. Es wurde nichts gestartet."), project: p.key)
            return false
        }
        undoKeys.removeAll { $0 == p.key }
        AccessibilityNotification.Announcement(L("\(p.shownName) is starting now.", "\(p.shownName) startet jetzt.")).post()
        return true
    }

    /// Going to the background ends every waiting deploy without a start (the app can no longer show "Undo").
    func cancelUndoOnLeave() { undoKeys = [] }

    /// The names of the deploys in the undo window, for the bar with "Undo"; nil while none waits.
    var undoNames: [String]? {
        let names = undoKeys.compactMap { k in projects.first(where: { $0.key == k })?.shownName }
        return names.isEmpty ? nil : names
    }
}
