// Deploy Center — Small parts of the main window: the look of a notice, and the VoiceOver rotors of the rows.

import SwiftUI

/// The one look of a notice above the list. `spoken` names its urgency for VoiceOver: the ground alone cannot.
struct BannerStyle: ViewModifier {
    let fill: Color
    var spoken: String = ""
    var vertical: CGFloat = 6
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12).padding(.vertical, vertical)
            .background(fill)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(spoken)
    }
}

/// The windows the header used to have a button each for, in one menu: the search field keeps its room. What waits there
/// is counted in the menu's title, so it is seen without opening it. The speed mode keeps its own chip while it is on.
struct HeaderWindows: View {
    @ObservedObject private var todo = TodoStore.shared
    @ObservedObject private var logins = LoginsOverview.shared
    @ObservedObject private var speed = SpeedWatch.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let open = todo.list?.open ?? 0, signIn = logins.needSignIn
        HStack(spacing: 12) {
            if speed.status?.active == true { SpeedBadge() }
            Menu {
                Button { openWindow(id: "hub") } label: { Label(L("Chat", "Chat"), systemImage: "bubble.left.and.text.bubble.right") }
                Button { openWindow(id: "todo") } label: {
                    Label(HeaderFold.listTitle(open), systemImage: todo.list?.auto?.on == true ? "sparkles" : "checklist")
                }
                Button { logins.show() } label: { Label(HeaderFold.loginsTitle(signIn), systemImage: "key") }
                Button { openWindow(id: "video") } label: { Label(L("Video editor", "Video-Editor"), systemImage: "film") }
                Button { openWindow(id: "speed") } label: { Label(L("Speed mode", "Speed-Modus"), systemImage: "bolt") }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.grid.2x2").accessibilityHidden(true)
                    Text(HeaderFold.windowsTitle(waiting: open + signIn)).font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(Color.secondary)
                .background(Capsule().fill(open + signIn > 0 ? Color.orange.opacity(0.18) : Color.clear))
                .overlay(Capsule().stroke(Color.secondary.opacity(0.4)))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Chat, your list, sign-ins, video editor and speed mode. The number: points on your list and apps that need a sign-in.",
                    "Chat, deine Liste, Anmeldungen, Video-Editor und Speed-Modus. Die Zahl: Punkte auf deiner Liste und Apps, die eine Anmeldung brauchen."))
        }
        // The list is read while the main window is open, so the count is there before the menu is.
        .task { await todo.watch() }
    }
}

/// VoiceOver rotors: from failed row to failed row, waiting to waiting, running to running.
private extension Item {
    /// The name as VoiceOver's rotor says it: stand-ins in demo mode, as on the rows.
    var rotorName: String { Demo.mask(name) }
}

struct StateRotors: ViewModifier {
    let rows: [Item]
    func body(content: Content) -> some View {
        let failed = rows.filter { Row.keyFigure($0) == .failed }
        let waiting = rows.filter { $0.hasNewCommits }
        let running = rows.filter { $0.state.isActive }
        return content
            .accessibilityRotor(L("Failed", "Fehlgeschlagen"), entries: failed, entryLabel: \.rotorName)
            .accessibilityRotor(L("Waiting", "Wartend"), entries: waiting, entryLabel: \.rotorName)
            .accessibilityRotor(L("Running", "Laufend"), entries: running, entryLabel: \.rotorName)
    }
}
