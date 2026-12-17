// Deploy Center — what the speed journal says over time: merges per hour, how long the backlog still takes,
// and pull requests that never get through. Pure, plus the views for them.

import SwiftUI
import AppKit

enum SpeedStats {
    /// Merges per hour over the last 24 hours, oldest first (the last bin is the running hour).
    static func hourly(_ entries: [SpeedJournalEntry], now: Double) -> [Int] {
        var bins = [Int](repeating: 0, count: 24)
        for e in entries where e.kind == "merge" && e.result == "merged" {
            let age = Int((now - e.at) / 3600)
            if e.at <= now && age < 24 { bins[23 - age] += 1 }
        }
        return bins
    }

    /// "Backlog empty in ~3 h at this pace"; nil with nothing waiting or nothing merged in the last hour.
    static func eta(backlog: Int, mergedLastHour: Int) -> String? {
        guard backlog > 0, mergedLastHour > 0 else { return nil }
        let hours = Double(backlog) / Double(mergedLastHour)
        if hours < 1 {
            let m = max(1, Int((hours * 60).rounded()))
            return L("At this pace the backlog is empty in ~\(m) min", "Bei diesem Tempo ist der Rückstau in ~\(m) min leer")
        }
        let h = max(1, Int(hours.rounded()))
        return L("At this pace the backlog is empty in ~\(h) h", "Bei diesem Tempo ist der Rückstau in ~\(h) h leer")
    }

    /// "Today 7 merged · record 12 · 3-day streak" over the journal's 14 days (IDEEN-NEU 176); nil when nothing was merged in them.
    /// The record is the best day of the window (today included); the streak counts the days in a row with a merge, ending today
    /// (or yesterday while today has none yet, so the morning does not read "streak 0").
    static func dayLine(_ entries: [SpeedJournalEntry], now: Date, calendar: Calendar = .current) -> String? {
        var perDay: [Date: Int] = [:]
        for e in entries where e.kind == "merge" && e.result == "merged" {
            perDay[calendar.startOfDay(for: Date(timeIntervalSince1970: e.at)), default: 0] += 1
        }
        guard !perDay.isEmpty else { return nil }
        let today = calendar.startOfDay(for: now)
        let n = perDay[today] ?? 0, record = perDay.values.max() ?? 0
        var day = n > 0 ? today : (calendar.date(byAdding: .day, value: -1, to: today) ?? today), streak = 0
        while (perDay[day] ?? 0) > 0 {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        var parts = [L("Today \(n) merged", "Heute \(n) gemergt"), L("record \(record)", "Rekord \(record)")]
        if streak >= 2 { parts.append(L("\(streak)-day streak", "\(streak) Tage in Folge")) }
        return parts.joined(separator: " · ")
    }

    struct Stuck: Equatable, Identifiable {
        let repo: String, pr: Int, url: String?, tries: Int, reason: String
        var id: String { "\(repo)#\(pr)" }
    }

    /// Pull requests whose attempts failed at least `min` times and were not merged since; most tries first.
    /// `entries` newest first (the newest reason wins).
    static func stuck(_ entries: [SpeedJournalEntry], min: Int = 2) -> [Stuck] {
        var done: Set<String> = [], tries: [String: Int] = [:], last: [String: SpeedJournalEntry] = [:]
        for e in entries {
            guard let repo = e.repo, let pr = e.pr else { continue }
            let key = "\(repo)#\(pr)"
            if e.result == "merged" && tries[key] == nil { done.insert(key) }
            guard e.result == "failed", !done.contains(key) else { continue }
            tries[key, default: 0] += 1
            if last[key] == nil { last[key] = e }
        }
        return last.compactMap { key, e -> Stuck? in
            let n = tries[key] ?? 0
            guard n >= min, let repo = e.repo, let pr = e.pr else { return nil }
            return Stuck(repo: repo, pr: pr, url: e.url ?? "https://github.com/\(repo)/pull/\(pr)", tries: n, reason: e.text ?? "")
        }
        .sorted { $0.tries != $1.tries ? $0.tries > $1.tries : $0.id < $1.id }
    }

    /// The journal lines from `from` to today, newest first (at most the 14 days the script keeps).
    static func entries(from: Date, now: Date = Date(), calendar: Calendar = .current) -> [SpeedJournalEntry] {
        var out: [SpeedJournalEntry] = []
        var day = calendar.startOfDay(for: now)
        let first = max(calendar.startOfDay(for: from), calendar.date(byAdding: .day, value: -14, to: day) ?? day)
        while day >= first {
            if let data = try? Data(contentsOf: SpeedJournal.file(for: day)) { out += SpeedJournal.parse(data, limit: .max) }
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return out
    }
}

/// In the live window: bars of merges per hour for 24 h, the remaining time, and the pull requests that hang.
struct SpeedHistory: View {
    let status: SpeedStatus?
    @State private var bins: [Int] = []
    @State private var stuck: [SpeedStats.Stuck] = []
    @State private var showStuck = false
    @State private var dayLine: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let s = status, s.active == true, let eta = SpeedStats.eta(backlog: s.backlog ?? 0, mergedLastHour: s.mergedLastHour ?? 0) {
                Text(eta).font(.caption).foregroundStyle(.secondary)
            }
            if let l = dayLine { Text(l).font(.caption).foregroundStyle(.secondary) }
            if bins.contains(where: { $0 > 0 }) { bars }
            if !stuck.isEmpty { hanging }
        }
        .task {
            while !Task.isCancelled {
                let now = Date()
                let r = await Task.detached { () -> ([Int], [SpeedStats.Stuck], String?) in
                    let long = SpeedStats.entries(from: now.addingTimeInterval(-14 * 86400), now: now)
                    let all = long.filter { $0.at >= now.timeIntervalSince1970 - 7 * 86400 }
                    return (SpeedStats.hourly(all, now: now.timeIntervalSince1970), SpeedStats.stuck(all), SpeedStats.dayLine(long, now: now))
                }.value
                (bins, stuck, dayLine) = r
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var bars: some View {
        let top = max(1, bins.max() ?? 1), total = bins.reduce(0, +)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(bins.enumerated()), id: \.offset) { n, v in
                Capsule().fill(v > 0 ? Color.orange : Color.secondary.opacity(0.2))
                    .frame(width: 8, height: max(2, 28 * CGFloat(v) / CGFloat(top)))
                    .help(L("\(23 - n) h ago: \(v) merged", "vor \(23 - n) h: \(v) gemergt"))
            }
            Text(L("merged per hour, last 24 h (\(total), peak \(top))", "gemergt je Stunde, letzte 24 h (\(total), Spitze \(top))"))
                .font(.caption).foregroundStyle(.secondary).padding(.leading, 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(total) merged in the last 24 hours", "\(total) in den letzten 24 Stunden gemergt"))
    }

    private var hanging: some View {
        DisclosureGroup(isExpanded: $showStuck) {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(stuck) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let u = p.url, let url = URL(string: u) { Link(p.id, destination: url) } else { Text(p.id) }
                            Text(L("\(p.tries) tries", "\(p.tries) Versuche")).foregroundStyle(.orange)
                            Text(p.reason).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                        }
                        .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
        } label: {
            Text(L("Hanging: \(stuck.count)", "Hängt: \(stuck.count)")).font(.callout.weight(.semibold))
        }
    }
}

/// "Deploy what waits": opens the window's confirmation, never deploys by itself.
struct SpeedDeployWaiting: View {
    @ObservedObject var store: Store
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let n = store.waiting.projects
        if n > 0 && !store.observer {
            Button(L("Deploy what waits (\(n)) …", "Wartendes jetzt ausliefern (\(n)) …")) {
                MainWindowFront.bringUp(openWindow)
                store.pendingDeployAll = true
            }
            .controlSize(.small)
        }
    }
}
