// The global "next waiting session" key (GlobalHotKey.nextWaiting): bringing the sessions window forward and
// opening the message field of the session that has waited longest.
import AppKit
import SwiftUI

extension SessionControlStore {
    static let openWindowRequest = Notification.Name("deployCenterOpenSessions")
    /// The global key: the sessions window comes forward with the message field of the session that has waited
    /// longest. Nothing is sent.
    func showNextWaiting() {
        nextWaitingAsked = Date()
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: Self.openWindowRequest, object: nil)
        // Without a menu bar icon and a main window nobody hears that: the app's own link opens one, which opens it.
        if MainWindowFront.existing == nil, !(UserDefaults.standard.object(forKey: "showMenuBar") as? Bool ?? true),
           let u = URL(string: "deploycenter://control") { NSWorkspace.shared.open(u) }
    }
}

/// Answers the key inside the sessions window: a fresh read, then the message field of the one waiting longest.
/// Only a list read after the key was pressed counts; a message already being written (`busy`) stays as it is.
struct AnswerNextWaiting: ViewModifier {
    @ObservedObject var store: SessionControlStore
    let busy: Bool
    let compose: (ControlSession) -> Void

    func body(content: Content) -> some View {
        content
            .task(id: store.nextWaitingAsked) { if store.nextWaitingAsked != nil { await store.refresh() } }
            .onChange(of: store.loadedAt, initial: true) { _, at in answer(readAt: at) }
    }

    private func answer(readAt: Date?) {
        guard let asked = store.nextWaitingAsked, let readAt, readAt >= asked else { return }
        store.nextWaitingAsked = nil
        guard Date().timeIntervalSince(asked) < 60, !busy else { return }
        if let next = SessionControlText.longestWaiting(store.live) { compose(next) }
        else { store.say(L("No session is waiting.", "Keine Sitzung wartet.")) }
    }
}
