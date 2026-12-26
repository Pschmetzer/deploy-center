// Deploy Center — The overview above the project list: what happened and where things stand, in one section that folds
// away. Folded it is a single line, so a small window keeps its rows. Warnings and filters stay outside it.

import SwiftUI

enum OverviewFold {
    static let key = "mainOverviewOpen"

    /// The section's line. Folded, it still says how much needs a look, so nothing waits unseen.
    static func title(open: Bool, needsLook: Int) -> String {
        let name = L("Overview", "Überblick")
        return open || needsLook <= 0 ? name : name + " · " + ControlRoomText.needLook(needsLook)
    }
}

struct OverviewSection<Content: View>: View {
    /// Read only while folded: open, the control room inside says it.
    let needsLook: () -> Int
    @ViewBuilder let content: () -> Content
    @AppStorage(OverviewFold.key) private var open = true

    var body: some View {
        VStack(spacing: 0) {
            Button { withCalmAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(OverviewFold.title(open: open, needsLook: open ? 0 : needsLook())).font(.caption.weight(.semibold))
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L("Shows or hides the overview", "Zeigt oder verbirgt den Überblick"))
            .accessibilityValue(open ? L("shown", "eingeblendet") : L("hidden", "ausgeblendet"))
            if open { content() }
        }
    }
}
