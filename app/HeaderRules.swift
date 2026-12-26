import Foundation

/// Pure rules for the main window's top bar: what is shown only when it matters (no UI here).
enum HeaderRules {
    /// The disk pill shows only when space gets short (under 50 GB), the level is not ok, or something is going on.
    static func diskPillVisible(freeGB: Double?, ok: Bool, busy: Bool) -> Bool {
        if busy || !ok { return true }
        guard let g = freeGB else { return true }   // unknown: show it, a silent gap would hide a problem
        return g < 50
    }

    /// "Awake" shows only when the Mac is kept awake (a deviation from macOS); the menu bar item stays for starting it.
    static func awakePillVisible(on: Bool) -> Bool { on }

    /// Today's failure rate is an alarm from 4 builds on when half or more failed: shown red, as a button.
    /// The figures are builds only (JournalStats.todaySummary): no pull request merges, no refused double starts.
    static func failureAlarm(all: Int, failed: Int) -> Bool { all >= 4 && failed * 2 >= all }

    /// "3 failed builds in 2 projects": today's failed builds; empty without any.
    static func failedBuildsText(_ t: JournalStats.Today) -> String {
        guard t.failedBuilds > 0 else { return "" }
        return L("\(plural(t.failedBuilds, "failed build", "failed builds")) in \(plural(t.failedProjects, "project", "projects"))",
                 "\(plural(t.failedBuilds, "fehlgeschlagener Build", "fehlgeschlagene Builds")) in \(plural(t.failedProjects, "Projekt", "Projekten"))")
    }

    /// "2 PRs stuck": pull requests whose last merge attempt today failed; empty without any.
    static func stuckPRsText(_ t: JournalStats.Today) -> String {
        guard t.stuckPRs > 0 else { return "" }
        return L("\(plural(t.stuckPRs, "PR", "PRs")) stuck", "\(plural(t.stuckPRs, "PR hängt", "PRs hängen"))")
    }

    /// The window subtitle's part about today: "12 builds today · 3 failed builds in 2 projects today · 2 PRs stuck".
    static func todayText(_ t: JournalStats.Today) -> String {
        var parts: [String] = []
        if t.builds > 0 { parts.append(L("\(plural(t.builds, "build", "builds")) today", "heute \(plural(t.builds, "Build", "Builds"))")) }
        // "today" again: a build that failed and was repaired since is not in the "Failed" filter below.
        if t.failedBuilds > 0 { parts.append(failedBuildsText(t) + L(" today", " heute")) }
        parts.append(stuckPRsText(t))
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The unread failures (newest first, at most 5) as lines for a tooltip; empty without any.
    static func failureList(_ messages: [Store.Message], since: Date, limit: Int = 5) -> String {
        let bad = messages.filter { !$0.ok && $0.date > since }.sorted { $0.date > $1.date }
        guard !bad.isEmpty else { return "" }
        var out = bad.prefix(limit).map { "\n• " + String(($0.text.split(separator: "\n").first ?? "").prefix(90)) }.joined()
        if bad.count > limit { out += "\n" + L("+\(bad.count - limit) more", "+\(bad.count - limit) weitere") }
        return "\n\n" + L("Unread failures:", "Ungelesene Fehler:") + out
    }

    /// From about 10 waiting pull requests or 20 commits in one group: the hint to deploy in parts; nil below.
    static func partsHint(_ items: [Item]) -> String? {
        let waiting = items.filter(\.hasNewCommits)
        let commits = waiting.map { $0.pendingCommits ?? 0 }.max() ?? 0
        let prs = waiting.map { $0.pendingPRs ?? 0 }.max() ?? 0
        guard commits >= 20 || prs >= 10 else { return nil }
        return L("deploy in parts", "in Teilen deployen")
    }

    /// The other rows with the same repo and branch whose waiting commits are the same (they can be ticked together).
    @MainActor static func sharing(_ item: Item, in rows: [Item]) -> [Item] {
        guard item.hasNewCommits, let k = RepoGroup.sharedKey(item) else { return [] }
        return rows.filter { Store.key($0) != Store.key(item) && $0.hasNewCommits && $0.deployable && !$0.state.isActive && RepoGroup.sharedKey($0) == k }
    }

    /// The message after a tick took other rows with it.
    static func tickedAlong(_ names: [String]) -> String {
        L("Also ticked, same commits: \(names.joined(separator: ", "))", "Mit angehakt, gleiche Commits: \(names.joined(separator: ", "))")
    }

    enum StampAge { case fresh, aging, old }
    /// The "as of" time: yellow after 5 minutes, red after twice the refresh interval (whichever is later).
    static func stampAge(minutes age: Int, refreshMinutes: Int) -> StampAge {
        if refreshMinutes > 0 && age > 2 * refreshMinutes && age > 5 { return .old }
        return age > 5 ? .aging : .fresh
    }
}

import SwiftUI

/// Red button in the top bar when half or more of today's builds failed; a click sorts failed projects first.
struct FailureAlarm: View {
    @Binding var sortOrder: String

    var body: some View {
        let today = JournalStats.todaySummary(SearchJournal.recent())
        if HeaderRules.failureAlarm(all: today.builds, failed: today.failedBuilds) {
            Button { sortOrder = "failed" } label: {
                Label(HeaderRules.failedBuildsText(today) + L(" today", " heute"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold)).foregroundStyle(Color.dangerText).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help(L("Click: projects with a failed build first", "Klick: Projekte mit fehlgeschlagenem Build zuerst"))
        }
    }
}

/// The footer's "as of 14:05 · 3 min ago"; red once it is older than twice the refresh interval.
struct ReadStamp: View {
    let at: Date
    let minutes: Int
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let age = max(0, Int(ctx.date.timeIntervalSince(at) / 60))
            let level = HeaderRules.stampAge(minutes: age, refreshMinutes: minutes)
            let old = level == .old
            Text(L("as of \(uiTime(at))", "Stand \(uiTime(at))"))
                .font(.caption).foregroundStyle(old ? Color.dangerText : level == .aging ? Color.warningText : Color.secondary).lineLimit(1)
                .help(L("Lists read \(age) min ago", "Listen vor \(age) Min. gelesen")
                      + (old ? L(": older than expected, reload with ⌘R", ": älter als erwartet, mit ⌘R neu laden") : ""))
        }
        .fixedSize()
    }
}

extension View {
    /// Each tab keeps its own sort order; one never visited takes over the current one.
    func sortPerTab(_ tab: String, _ order: Binding<String>) -> some View {
        onChange(of: tab) { old, new in
            UserDefaults.standard.set(order.wrappedValue, forKey: "sortOrder." + old)
            if let own = UserDefaults.standard.string(forKey: "sortOrder." + new) { order.wrappedValue = own }
        }
    }

    /// Each tab keeps which repo groups are folded; a tab never visited takes over the current state.
    func collapsedPerTab(_ tab: String, _ raw: Binding<String>) -> some View {
        onChange(of: tab) { old, new in
            UserDefaults.standard.set(raw.wrappedValue, forKey: "collapsedRepos." + old)
            if let own = UserDefaults.standard.string(forKey: "collapsedRepos." + new) { raw.wrappedValue = own }
        }
    }
}
