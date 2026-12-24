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
