// The "Today" part of the snapshot (Mac only), split from DeploySnapshot.swift to keep both files short.

import Foundation

extension DeploySnapshot {
    struct Today: Codable, Equatable {
        /// Claude Code sessions: the desktop app's (all accounts) and, when known, the cloud ones.
        struct Sessions: Codable, Equatable {
            // The desktop app's counts; nil when only the cloud ones are known (never shown as 0 then).
            var running: Int? = nil
            var waiting: Int? = nil   // waiting on you
            var done: Int? = nil      // done but still open
            var stopped: Int? = nil   // stopped (limit, error, cut off)
            var cloudOpen: Int? = nil
            var cloudWaiting: Int? = nil
            var cloudStuck: Int? = nil
            /// Waiting on you, this Mac's and the cloud's; nil when neither is known. Both widgets count with it.
            var allWaiting: Int? { waiting == nil && cloudWaiting == nil ? nil : (waiting ?? 0) + (cloudWaiting ?? 0) }
        }
        /// Deploys that ended today (the journal); the running ones are `building` of the snapshot.
        struct Deploys: Codable, Equatable { let live: Int; let failed: Int }
        /// `partial`: one owner could not be read, so the numbers may be low (nil from older apps).
        struct PRs: Codable, Equatable { let mergedToday: Int; let conflicts: Int; var partial: Bool? = nil }
        /// The load guard: "green", "yellow" or "red", and the free memory in whole GB. The rest is for the
        /// "Mac load" widget; nil from older apps and whenever it is not known.
        struct Mac: Codable, Equatable {
            let level: String
            let freeGB: Int?
            var diskFreeGB: Int? = nil
            /// The system's thermal state: "nominal", "fair", "serious" or "critical".
            var thermal: String? = nil
            /// Heavy checks running now and how many the guard lets run at once.
            var checks: Int? = nil
            var checksCap: Int? = nil
            /// The load brake is paused by hand until then (`deploys perf brake pause`).
            var brakeUntil: Date? = nil
            /// Swap in use, in whole GB (the guard's reading); nil when not known.
            var swapUsedGB: Int? = nil
            /// Load per core, one decimal; the hottest CPU sensor in whole °C. Nil when not known, never 0.
            var loadPerCore: Double? = nil
            var celsius: Int? = nil
            /// The last three hours in steps of ten minutes, oldest first (app/MacLoadHistory.swift); nil without a history.
            var history: [Step]? = nil
            /// The worst level and the highest load per core of ten minutes; both nil when nothing was measured.
            struct Step: Codable, Equatable {
                var level: String? = nil
                var load: Double? = nil
            }
        }
        /// One Claude account for the "Claude state" widget: how full its week is and when it resets.
        /// `name` is already masked when the Mac app was in demo mode. Nil values are unknown, never 0.
        struct ClaudeAccount: Codable, Equatable {
            let name: String
            var weekPercent: Int? = nil
            var resetsAt: Date? = nil
            /// Not full and signed in; false = at its limit or signed out.
            var ready: Bool = true
            var active: Bool = false
        }
        struct Item: Codable, Equatable, Identifiable {
            enum Kind: String, Codable { case failed, conflict, waiting, stopped, stuck, mac }
            let kind: Kind
            let title: String         // already masked when the Mac app was in demo mode
            let detail: String
            /// Set by `sorted` for a second entry with the same kind and title, so the ids stay apart in a list.
            var seq: Int? = nil
            /// The session this row is about (desktop session id or cloud "repo#branch"), so the app can open it; nil in demo mode.
            var ref: String? = nil
            /// Kind and title only: a changed detail ("2 h" → "3 h") is the same row, not a new one.
            var id: String { kind.rawValue + "/" + title + (seq.map { "#\($0)" } ?? "") }
        }
        /// Claude Code sessions on this Mac that need a look, as `deploys control count --json` counts them.
        struct Control: Codable, Equatable {
            let stuck: Int, asking: Int, waiting: Int
        }
        /// What the control room's heading is made of, counted before the list is grouped and cut. `old`: stopped or
        /// stuck for more than `oldHours`, counted apart from `stopped`. Nil from older apps.
        struct Counts: Codable, Equatable {
            var failed = 0, waiting = 0, stopped = 0, old = 0, conflicts = 0, mac = 0
            static let oldHours = 7 * 24
        }
        /// The start of the day the numbers belong to: on another day the widget shows them as unknown.
        let day: Date
        var sessions: Sessions? = nil
        var deploys: Deploys? = nil
        var prs: PRs? = nil
        var mac: Mac? = nil
        var control: Control? = nil
        /// Claude accounts with their weekly use and reset (nil when the app has no reading yet).
        var claude: [ClaudeAccount]? = nil
        /// Open Codex findings and how many are high (the "Codex" widget); nil when not known.
        struct Codex: Codable, Equatable { let open: Int; let high: Int }
        var codex: Codex? = nil
        /// What needs a look, most urgent first; at most eight.
        var attention: [Item] = []
        /// How many items there were before the cut to eight, for "+N more".
        var attentionTotal: Int = 0
        var counts: Counts? = nil

        static let maxItems = 8
        /// Most urgent first: failed deploys, a red Mac, conflicts, sessions that wait on you, stopped, stuck.
        static func sorted(_ items: [Item]) -> [Item] {
            let order: [Item.Kind: Int] = [.failed: 0, .mac: 1, .conflict: 2, .waiting: 3, .stopped: 4, .stuck: 5]
            let ordered = items.enumerated().sorted { a, b in
                let oa = order[a.element.kind] ?? 9, ob = order[b.element.kind] ?? 9
                return oa != ob ? oa < ob : a.offset < b.offset
            }.map(\.element)
            var seen: [String: Int] = [:]
            return ordered.prefix(maxItems).map { item in
                var i = item
                i.seq = nil
                let key = i.id, n = seen[key, default: 0]
                seen[key] = n + 1
                if n > 0 { i.seq = n }
                return i
            }
        }
        /// These numbers, only when they are of the day `date` falls in.
        func current(at date: Date, calendar: Calendar = .current) -> Today? {
            calendar.isDate(day, inSameDayAs: date) ? self : nil
        }
    }
}

extension DeploySnapshot {
    /// The next scheduled deploy still ahead of `date`: a time in the past is not "next".
    func upcomingRun(at date: Date) -> NextRun? { nextScheduled.flatMap { $0.at > date ? $0 : nil } }

    /// All planned deploys still ahead of `date`, soonest first, each once, at most `limit`: the list when the
    /// snapshot has one, else `nextScheduled` alone (older apps).
    func upcomingRuns(at date: Date, limit: Int = 50) -> [NextRun] {
        var seen = Set<String>(), out: [NextRun] = []
        for r in (scheduled ?? nextScheduled.map { [$0] } ?? []).sorted(by: { $0.at < $1.at }) where r.at > date {
            if seen.insert("\(r.name)|\(r.platform)|\(r.at.timeIntervalSince1970)").inserted { out.append(r) }
            if out.count == limit { break }
        }
        return out
    }
}
