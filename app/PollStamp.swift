// Deploy Center — the footer's note while the app refreshes less often (PollPace): how old the lists are, and "Now".

import SwiftUI

struct PollStamp: View {
    /// The oldest list on screen; nil before the first load.
    let loadedAt: Date?
    /// Less than a tenth of GitHub's hourly budget is left (the app then reloads half as often).
    var budgetLow = false
    let refresh: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            PollStampLine(loadedAt: loadedAt, now: context.date, budgetLow: budgetLow, refresh: refresh)
        }
        .fixedSize()
    }

    enum Why { case power, load, github }

    /// Why the lists are read less often; nil when they are not. The rarest and most telling reason first.
    nonisolated static func why(factor: Int, loaded: Bool, budgetLow: Bool) -> Why? {
        budgetLow ? .github : (factor <= 1 ? nil : (loaded ? .load : .power))
    }

    /// What VoiceOver reads: the age and why the lists are not newer.
    nonisolated static func spoken(_ at: Date, now: Date, why: Why = .power) -> String {
        let min = max(0, Int(now.timeIntervalSince(at) / 60))
        let reason: String
        switch why {
        case .power: reason = L("to save power", "um Strom zu sparen")
        case .load: reason = L("because this Mac is overloaded", "weil dieser Mac überlastet ist")
        case .github: reason = L("because the GitHub limit is nearly reached", "weil das GitHub-Limit fast erreicht ist")
        }
        return L("Updated \(min) minutes ago. The app refreshes less often \(reason).",
                 "Vor \(min) Minuten aktualisiert. Die App aktualisiert seltener, \(reason).")
    }

    nonisolated static func text(_ at: Date, now: Date, why: Why = .power) -> String {
        let min = max(0, Int(now.timeIntervalSince(at) / 60))
        let reason: String
        switch why {
        case .power: reason = L("saving power", "Stromsparen")
        case .load: reason = L("Mac overloaded", "Mac überlastet")
        case .github: reason = L("GitHub limit nearly reached", "GitHub-Limit fast erreicht")
        }
        return L("Updated \(min) min ago (\(reason))", "Vor \(min) Min. aktualisiert (\(reason))")
    }
}

private struct PollStampLine: View {
    let loadedAt: Date?
    let now: Date
    let budgetLow: Bool
    let refresh: () -> Void

    var body: some View {
        let loaded = PollPace.overloaded || PollPace.thermalDoubles(ProcessInfo.processInfo.thermalState)
        if let why = PollStamp.why(factor: PollPace.now, loaded: loaded, budgetLow: budgetLow), let at = loadedAt {
            HStack(spacing: 4) {
                Text(PollStamp.text(at, now: now, why: why)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityLabel(PollStamp.spoken(at, now: now, why: why))
                Button(L("Now", "Jetzt"), action: refresh).buttonStyle(.link).font(.caption)
                    .accessibilityLabel(L("Refresh now", "Jetzt aktualisieren"))
            }
        }
    }
}
