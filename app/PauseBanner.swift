// Deploy Center — The line above the footer while updating is paused: until when, and "Resume".

import SwiftUI

struct PauseBanner: View {
    @ObservedObject var store: Store
    @AppStorage(RefreshPause.key) private var until: Double = 0

    var body: some View {
        if until > Date().timeIntervalSince1970 {
            let end = uiTimeOrDay(Date(timeIntervalSince1970: until))
            HStack(spacing: 8) {
                Image(systemName: "pause.circle.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(L("Updating is paused until \(end)", "Aktualisierung pausiert bis \(end)")).font(.callout)
                Spacer()
                Button(L("1 h longer", "1 Std. länger")) { RefreshPause.pause(until: Date(timeIntervalSince1970: until + 3600)) }.controlSize(.small)
                let tomorrow = RefreshPause.tomorrow(after: Date())
                if tomorrow.timeIntervalSince1970 > until {
                    Button(L("Until tomorrow", "Bis morgen")) { RefreshPause.pause(until: tomorrow) }.controlSize(.small)
                }
                Button(L("Resume", "Fortsetzen")) { store.resumeUpdating() }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            // The line goes by itself when the time is over.
            .task(id: until) {
                let left = until - Date().timeIntervalSince1970
                try? await Task.sleep(nanoseconds: UInt64(max(0, left) * 1_000_000_000))
                if !Task.isCancelled, !RefreshPause.active { RefreshPause.resume() }
            }
        }
    }
}
