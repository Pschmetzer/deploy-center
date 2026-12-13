// Deploy Center — what grew since yesterday, and starting the free-space history again.

import SwiftUI

struct SinceYesterdayButton: View {
    let categories: [String: Int]
    @State private var open = false

    var body: some View {
        if let grew = DiskWeekly.sinceYesterday(now: categories, snapshots: DiskWeekly.load()) {
            Button(L("Grown since yesterday …", "Seit gestern gewachsen …")) { open.toggle() }
                .buttonStyle(.link).font(.caption)
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        if grew.isEmpty { Text(L("Nothing grew noticeably.", "Nichts ist merklich gewachsen.")) }
                        ForEach(grew.prefix(8), id: \.id) { c in
                            HStack { Text(DiskText.name(c.id)); Spacer(); Text("+" + DiskText.gb(c.delta)).monospacedDigit() }
                                .accessibilityElement(children: .combine)
                        }
                    }
                    .font(.callout).padding(12).frame(width: 300)
                }
        }
    }
}

struct DiskHistoryResetButton: View {
    var body: some View {
        Button(L("Start the history again", "Verlauf neu beginnen")) { Task { await DiskModel.shared.resetHistory() } }
            .buttonStyle(.link).font(.caption)
            .help(L("For a wrong forecast. The old points stay in a backup file next to the history.",
                    "Bei falscher Prognose. Die alten Werte bleiben als Sicherungsdatei neben dem Verlauf."))
    }
}
