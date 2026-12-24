// Deploy Center for iPhone — Why a button is off or a deploy is locked: a lock and at most two lines, all of it on a tap.
// VoiceOver reads the whole text either way.

import SwiftUI

struct ReasonText: View {
    let text: String
    @State private var all = false

    var body: some View {
        Button { all.toggle() } label: {
            Label(text, systemImage: "lock")
                .lineLimit(all ? nil : 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint(all ? L("Shows less", "Zeigt weniger") : L("Shows all of it", "Zeigt alles"))
    }
}
