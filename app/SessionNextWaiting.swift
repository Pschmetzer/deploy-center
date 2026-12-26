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

extension SessionControlText {
    /// Who gets the message to "all waiting": those of them the person left ticked (all, until one is unticked).
    static func pickedTargets(_ live: [ControlSession], without: Set<String>) -> [ControlSession] {
        waitingTargets(live).filter { !without.contains($0.session) }
    }
    /// The ready-made common answer. A message like any other: it approves no permission question.
    static var nextStepAnswer: String { L("Yes, do the next step.", "Ja, mach den nächsten Schritt.") }
}

/// The top of the "all waiting" sheet: who gets the message (each with what it was last at, unticked ones are left out)
/// and the ready-made answer. It only fills the field; nothing is sent from here.
struct SessionRecipients: View {
    let live: [ControlSession]
    @Binding var unpicked: Set<String>
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SessionControlText.targetsLine(SessionControlText.pickedTargets(live, without: unpicked)))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SessionControlText.waitingTargets(live)) { s in
                        Toggle(isOn: Binding(get: { !unpicked.contains(s.session) },
                                             set: { on in if on { unpicked.remove(s.session) } else { unpicked.insert(s.session) } })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Demo.mask(s.folder))
                                if !Demo.on, let c = SessionControlText.sheetContext(s) {
                                    Text(c).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
            Button(SessionControlText.nextStepAnswer) { text = SessionControlText.nextStepAnswer }
                .controlSize(.small)
                .help(L("Fills the message; it is sent only after Queue", "Füllt die Nachricht; gesendet wird erst nach Vormerken"))
        }
    }
}
