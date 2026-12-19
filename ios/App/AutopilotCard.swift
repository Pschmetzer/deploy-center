// Deploy Center for iPhone — The Mac's autopilot on the list: open pull requests, merged today, what went live
// today, speed mode, disk and the Claude limit. From the iPhone link (iCloud Keychain); shows only, starts nothing.

import SwiftUI

struct AutopilotCard: View {
    @ObservedObject var store: PhoneStore
    /// A state older than this says nothing any more.
    static let staleAfter: TimeInterval = 24 * 3600

    var body: some View {
        if !store.demo, !store.ignoreLink, let s = store.autopilot, Date().timeIntervalSince(s.at) < Self.staleAfter {
            let a = s.autopilot
            let live = store.projects.filter { $0.liveAt.map { Calendar.current.isDateInToday($0) } ?? false }.count
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Autopilot", "Autopilot"), systemImage: a.speedOn == true ? "bolt.fill" : "bolt.slash").font(.subheadline.weight(.semibold))
                Text([a.openPRs.map { L("\($0) open PRs", "\($0) offene PRs") },
                      a.mergedToday(at: Date()).map { L("\($0) merged today", "\($0) heute gemergt") },
                      L("\(live) live today", "\(live) heute live")].compactMap { $0 }.joined(separator: " · "))
                if let on = a.speedOn { Text(on ? L("Speed mode on", "Speed-Modus an") : L("Speed mode off", "Speed-Modus aus")).font(.footnote).foregroundStyle(.secondary) }
                if let c = a.conflicts, c > 0 { Text(L("Merge conflicts: \(c)", "Merge-Konflikte: \(c)")).font(.footnote).foregroundStyle(Color.warningText) }
                if let d = a.diskFullInDays { Text(L("Mac storage full in \(plural(d, ("day", "Tag"), ("days", "Tagen")))", "Mac-Speicher voll in \(plural(d, ("day", "Tag"), ("days", "Tagen")))")).font(.footnote).foregroundStyle(Color.warningText) }
                if a.claudeLimited == true {
                    Text(a.claudeResetsAt.map { L("Claude limit reached until ", "Claude-Limit erreicht bis ") + $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)) }
                         ?? L("Claude limit reached", "Claude-Limit erreicht")).font(.footnote).foregroundStyle(Color.warningText)
                }
                Text(L("From your Mac, ", "Von deinem Mac, ") + relative(s.at)).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
