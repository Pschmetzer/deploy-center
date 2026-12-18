// Deploy Center for iPhone — The undo window before a deploy starts (IDEEN-72 C61). Starts nothing itself.

import Foundation

extension PhoneStore {
    /// False when the person took the deploy back during the wait; true at once when the window is off.
    func waitOutUndo(_ p: PhoneProject) async -> Bool {
        guard UndoWindow.seconds > 0 else { return true }
        undoKey = p.key
        for _ in 0..<UndoWindow.steps(UndoWindow.seconds) where undoKey == p.key { try? await Task.sleep(for: .milliseconds(250)) }
        guard undoKey == p.key else { say(L("Deploy of \(p.shownName) taken back.", "Deploy von \(p.shownName) zurückgenommen.")); return false }
        undoKey = nil
        return true
    }
}
