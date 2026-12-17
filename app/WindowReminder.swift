// Deploy Center — an opt-in reminder for the deploy window: when a closed window opens and something waits to go live,
// one notification says so. It reminds; it never deploys. Checked at most every 5 minutes, only while the switch is on.

import Foundation

@MainActor
enum WindowReminder {
    static let key = "windowOpenReminder"
    private static var lastCheck = Date.distantPast
    private static var wasDenied: Bool?

    /// True when the window just opened (it was closed at the last look) and something waits. Pure.
    nonisolated static func opened(wasDenied: Bool?, nowDenied: Bool, waitingProjects: Int) -> Bool {
        wasDenied == true && !nowDenied && waitingProjects > 0
    }

    static func checkIfDue(store: Store, now: Date = Date()) {
        guard UserDefaults.standard.bool(forKey: key), now.timeIntervalSince(lastCheck) >= 300 else { return }
        lastCheck = now
        Task {
            guard let w = try? await Tool.json(["window", "--json"], as: WindowReply.self, timeout: 30) else { return }
            let before = wasDenied
            wasDenied = w.denied
            let waiting = store.waiting
            if opened(wasDenied: before, nowDenied: w.denied, waitingProjects: waiting.projects) {
                Notify.remind(L("The deploy window is open", "Das Deploy-Fenster ist offen"), Store.reminderText(waiting), id: "window-open") { _ in }
            }
        }
    }
}
