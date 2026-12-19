// Deploy Center for iPhone — The card with what the Mac's phone feed tells: freeze window, deploys today, on call, budget,
// expiring domains. Shown under the summary on the list; nothing here starts anything.

import SwiftUI

struct FeedCard: View {
    @ObservedObject var store: PhoneStore

    var body: some View {
        if let f = store.demo ? DemoData.feed() : (store.ignoreLink ? nil : store.feed) {
            let lines = FeedWords.lines(f, hideNames: PhoneStore.hideNames, showCosts: ManagedConfig.current.costs(user: true))
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        Label(l.text, systemImage: l.symbol)
                            .font(.subheadline)
                            .foregroundStyle(l.tone == .alert ? Color.errorText : l.tone == .warning ? Color.warningText : Color.primary)
                    }
                    if let bars = FeedWords.bars(f.deploys?.perDay) {
                        HStack(alignment: .bottom, spacing: 2) {
                            ForEach(Array(bars.enumerated()), id: \.offset) { _, b in
                                RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor.opacity(0.7)).frame(width: 6, height: max(2, 22 * b))
                            }
                        }
                        .accessibilityLabel(L("Deploys per day, last two weeks", "Deploys pro Tag, letzte zwei Wochen"))
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
