// Deploy Center for iPhone — The undo window before a deploy starts (IDEEN-72 C61). Starts nothing itself.

import Foundation

extension PhoneStore {
    /// False when the person took the deploy back during the wait; true at once when the window is off.
    func waitOutUndo(_ p: PhoneProject) async -> Bool {
        guard UndoWindow.seconds > 0 else { return true }
        // A list, not one key: "Deploy all" and two quick deploys wait side by side, and none pushes another out.
        undoKeys.append(p.key)
        for _ in 0..<UndoWindow.steps(UndoWindow.seconds) where undoKeys.contains(p.key) { try? await Task.sleep(for: .milliseconds(250)) }
        guard undoKeys.contains(p.key) else { say(L("Deploy of \(p.shownName) cancelled. Nothing was started.", "Deploy von \(p.shownName) abgebrochen. Es wurde nichts gestartet.")); return false }
        undoKeys.removeAll { $0 == p.key }
        return true
    }

    /// The names of the deploys in the undo window, for the bar with "Undo"; nil while none waits.
    var undoNames: [String]? {
        let names = undoKeys.compactMap { k in projects.first(where: { $0.key == k })?.shownName }
        return names.isEmpty ? nil : names
    }
}
