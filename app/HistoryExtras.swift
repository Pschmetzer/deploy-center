// Deploy Center — the history's extras: a day as a time line over all projects, the pull requests of a deploy,
// and the week as a picture to share.

import SwiftUI
import AppKit

enum DayLine {
    struct Mark: Equatable {
        /// 0 = midnight, 1 = the next midnight.
        let position: Double
        let failed: Bool
        let text: String
        /// The kind's own color: a skipped, cancelled or preview entry is not a green live deploy.
        let color: Color
    }

    static func marks(_ entries: [JournalEntry], calendar: Calendar = .current, mask: (String) -> String = { $0 }) -> [Mark] {
        entries.map { e in
            let since = e.at.timeIntervalSince(calendar.startOfDay(for: e.at))
            // The day's real length: 23 or 25 hours on the days the clocks change.
            let length = calendar.dateInterval(of: .day, for: e.at)?.duration ?? 86_400
            return Mark(position: min(1, max(0, since / max(length, 1))), failed: e.kind == .failed || e.kind == .rollback,
                        text: "\(mask(e.name)) – \(e.kind.title)")
        }.sorted { $0.position < $1.position }
    }
}

/// One line per day above its entries: a dot per deploy, red for failed and rolled back.
struct DayTimeline: View {
    let entries: [JournalEntry]

    var body: some View {
        let marks = DayLine.marks(entries, mask: Demo.mask)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 3)
                ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                    Circle().fill(m.failed ? Color.dangerText : Color.good).frame(width: 8, height: 8)
                        .offset(x: m.position * max(0, g.size.width - 8))
                        .help(m.text)
                }
            }.frame(height: 12)
        }
        .frame(height: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Time line: \(marks.count) entries, \(marks.filter(\.failed).count) failed or rolled back",
                              "Zeitleiste: \(marks.count) Einträge, \(marks.filter(\.failed).count) fehlgeschlagen oder zurückgerollt"))
    }
}

struct JournalPRList: View {
    let prs: [ShippedPR]
    var repo: String? = nil
    var mask: (String) -> String = Demo.mask

    var body: some View {
        DisclosureGroup(prs.count == 1 ? L("1 pull request", "1 Pull Request") : L("\(prs.count) pull requests", "\(prs.count) Pull Requests")) {
            ForEach(prs) { p in
                Text(GitHost.prLabel(repo, p.n) + " " + (Demo.on ? mask(p.title) : p.title)).font(.caption).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

enum WeekCardData {
    /// Pull requests that went live in the last `days` days, each counted once per repository (or project).
    static func prsLive(_ entries: [JournalEntry], days: Int = 7, now: Date = Date()) -> Int {
        let from = now.addingTimeInterval(-Double(days) * 86_400)
        var seen = Set<String>()
        for e in entries where e.at >= from && (e.kind == .live || e.kind == .forced) {
            for p in e.prs ?? [] { seen.insert("\(e.repo ?? e.name)#\(p.n)") }
        }
        return seen.count
    }
}

struct WeekCard: View {
    let prs: Int
    let deploys: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "paperplane.fill").foregroundStyle(.white)
                    .padding(7).background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor))
                Text("Deploy Center").font(.headline).foregroundStyle(.white)
            }
            Text(prs == 1 ? L("1 PR live", "1 PR live") : L("\(prs) PRs live", "\(prs) PRs live"))
                .font(.system(size: 54, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            Text(L("in the last 7 days, \(deploys) \(deploys == 1 ? "deploy" : "deploys")", "in den letzten 7 Tagen, \(deploys) \(deploys == 1 ? "Deploy" : "Deploys")"))
                .font(.title3).foregroundStyle(.white.opacity(0.8))
            Text("github.com/\(Updater.repo)").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(28).frame(width: 420, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.16), Color(red: 0.18, green: 0.11, blue: 0.32)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    @MainActor static func copy(prs: Int, deploys: Int) {
        let r = ImageRenderer(content: WeekCard(prs: prs, deploys: deploys)); r.scale = 2
        guard let image = r.nsImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}
