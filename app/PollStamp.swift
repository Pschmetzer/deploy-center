// Deploy Center — the footer's note while the app refreshes less often (PollPace): how old the lists are, and "Now".

import SwiftUI

struct PollStamp: View {
    /// The oldest list on screen; nil before the first load.
    let loadedAt: Date?
    let refresh: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            PollStampLine(loadedAt: loadedAt, now: context.date, refresh: refresh)
        }
        .fixedSize()
    }

    /// What VoiceOver reads: the age and why the lists are not newer.
    nonisolated static func spoken(_ at: Date, now: Date) -> String {
        let min = max(0, Int(now.timeIntervalSince(at) / 60))
        return L("Updated \(min) minutes ago. The app refreshes less often to save power.",
                 "Vor \(min) Minuten aktualisiert. Die App aktualisiert seltener, um Strom zu sparen.")
    }

    nonisolated static func text(_ at: Date, now: Date) -> String {
        let min = max(0, Int(now.timeIntervalSince(at) / 60))
        return L("Updated \(min) min ago (saving power)", "Vor \(min) Min. aktualisiert (Stromsparen)")
    }
}

private struct PollStampLine: View {
    let loadedAt: Date?
    let now: Date
    let refresh: () -> Void

    var body: some View {
        if PollPace.now > 1, let at = loadedAt {
            HStack(spacing: 4) {
                Text(PollStamp.text(at, now: now)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityLabel(PollStamp.spoken(at, now: now))
                Button(L("Now", "Jetzt"), action: refresh).buttonStyle(.link).font(.caption)
                    .accessibilityLabel(L("Refresh now", "Jetzt aktualisieren"))
            }
        }
    }
}
