// Deploy Center — The small picture the Mac app hands to its widgets and the iOS companion.
// Foundation only: the Mac app, the widget extension and the iOS app all compile this file.

import Foundation

struct DeploySnapshot: Codable, Equatable {
    struct Saving: Codable, Equatable {
        let before: Double   // average build cost a day before auto-deploy was turned off
        let after: Double    // and since, whole days only
        var month: Double { max(0, before - after) * 30 }
    }
    struct Project: Codable, Equatable, Identifiable {
        enum Status: String, Codable { case waiting, building, failed }
        let name: String          // already masked when the Mac app was in demo mode
        let platform: String      // "Vercel" or "Render"
        let status: Status
        let commits: Int
        let prs: Int
        let since: Date?          // oldest commit waiting, or when the deploy started
        let message: String?      // newest commit message, masked in demo mode
        /// The provider's own id ("Vercel/prj_…"), so two projects of one name (two teams) stay apart.
        /// Last and optional: older snapshots and the Mac app's rows without it still decode and build.
        var key: String? = nil
        /// A failed row an autofix is already working on (Mac only). Last and optional.
        var autofix: Bool? = nil
        var id: String { key ?? (platform + "/" + name) }
    }

    struct PlatformCount: Codable, Equatable {
        let platform: String      // "Vercel", "Render", …
        let waiting: Int          // projects
        let prs: Int
        let building: Int
        let failed: Int
        /// Commits of the waiting projects. Nil from older apps; last and optional so those still decode.
        var commits: Int? = nil
    }

    static let version = 1
    var version = Self.version
    var at: Date
    let demo: Bool
    var waitingProjects: Int
    var waitingCommits: Int
    var waitingPRs: Int
    var building: Int
    var failed: Int
    /// The counts of each platform (all rows, not only the ten in `projects`), so a widget can
    /// show one platform. Nil from older apps.
    var byPlatform: [PlatformCount]? = nil
    let saving: Saving?
    /// Building and failed first, then waiting by the number of PRs; at most ten.
    var projects: [Project]
    /// "en" or "de": the language the Mac app shows, so its widgets match it. Nil from older apps.
    var language: String? = nil
    /// false: the iOS app has no account yet, so "nothing waits" would not be true. Nil from the Mac.
    var connected: Bool? = nil
    /// The next deploy that a schedule will start (a deploy window or a timer). Nil: none is planned, or an
    /// older app that does not write it. The widget only shows it; nothing here starts a deploy.
    var nextScheduled: NextRun? = nil
    /// Mac: until when the app vouches for these numbers; past it the app has not run. Nil from older apps and the iPhone.
    var validUntil: Date? = nil

    /// The day at a glance for the "Today" widget (Mac only). Nil from older apps and the iPhone.
    /// Last and optional, so older snapshots still decode. Every part is optional too: a source that is
    /// switched off or did not answer is unknown ("–"), never 0.
    var today: Today? = nil

    /// What the autopilot does (speed mode, pull request backlog, disk, Claude account limit). Mac only, and the
    /// iPhone gets the same value through iCloud Keychain. Last and optional; every part is optional too:
    /// unknown is nil, never 0.
    var autopilot: Autopilot? = nil

    /// Every project by name, for the picker of the "Project state" control (iPhone). Nil from the Mac, from older
    /// apps and with "Unlock on open". Last and optional.
    var catalog: [Ref]? = nil

    /// Projects whose live deploy is the newest commit and healthy ("12 projects up to date"). Nil from the Mac, from
    /// older apps and when not counted. Last and optional.
    var upToDate: Int? = nil
    /// When the most recent project went live ("Last deployed 2 h ago"). Nil when unknown. Last and optional.
    var liveAt: Date? = nil

    struct Ref: Codable, Equatable {
        let key: String, name: String, platform: String
    }

    struct Autopilot: Codable, Equatable {
        /// The start of the day the numbers belong to ("merged today" is unknown on another day).
        let day: Date
        var speedOn: Bool? = nil
        var speedActive: Bool? = nil
        /// Open pull requests and how many of them conflict (`deploys prs --json`).
        var openPRs: Int? = nil
        var conflicts: Int? = nil
        var mergedToday: Int? = nil
        /// Open pull requests at most once an hour, oldest first, at most 24 values.
        var trend: [Int]? = nil
        var diskFreeGB: Int? = nil
        /// Days until the disk is full at the current rate; nil when the trend says nothing credible.
        var diskFullInDays: Int? = nil
        /// The Claude account the merges and fixes run with is at its limit.
        var claudeLimited: Bool? = nil
        var claudeResetsAt: Date? = nil
        /// Projects whose waiting changes the Mac rates as risky, "Vercel/<project name>" or "Render/<service id>" → "red|<why>" or "yellow|<why>".
        var risks: [String: String]? = nil

        func mergedToday(at date: Date, calendar: Calendar = .current) -> Int? {
            calendar.isDate(day, inSameDayAs: date) ? mergedToday : nil
        }
    }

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
            /// Kind and title only: a changed detail ("2 h" → "3 h") is the same row, not a new one.
            var id: String { kind.rawValue + "/" + title + (seq.map { "#\($0)" } ?? "") }
        }
        /// Claude Code sessions on this Mac that need a look, as `deploys control count --json` counts them.
        struct Control: Codable, Equatable {
            let stuck: Int, asking: Int, waiting: Int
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
        /// What needs a look, most urgent first; at most eight.
        var attention: [Item] = []
        /// How many items there were before the cut to eight, for "+N more".
        var attentionTotal: Int = 0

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

    struct NextRun: Codable, Equatable {
        let name: String          // already masked when the Mac app was in demo mode
        let platform: String      // empty for a schedule that covers every platform
        let at: Date
    }

    /// The next time a daily schedule ("HH:MM", optionally Monday to Friday) fires after `now`; nil for a bad time.
    static func nextDaily(at hhmm: String, weekdaysOnly: Bool, after now: Date, calendar: Calendar = .current) -> Date? {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        var comps = DateComponents(); comps.hour = parts[0]; comps.minute = parts[1]; comps.second = 0
        var from = now
        for _ in 0..<8 {
            guard let d = calendar.nextDate(after: from, matching: comps, matchingPolicy: .nextTime) else { return nil }
            let wd = calendar.component(.weekday, from: d)   // 1 = Sunday, 7 = Saturday
            if !weekdaysOnly || (2...6).contains(wd) { return d }
            from = d
        }
        return nil
    }

    /// English or German by a language code ("de", "de-DE" give German; nil gives the system's first).
    /// The iOS app and the widgets pick their texts with it, so both follow the same rule.
    static func localized(_ language: String?, _ en: String, _ de: String) -> String {
        isGerman(language ?? Self.systemLanguage(Locale.preferredLanguages)) ? de : en
    }
    /// The first of the person's languages that the apps have texts in ("fr", "de" gives German, not English).
    static func systemLanguage(_ preferred: [String]) -> String {
        preferred.first { $0.hasPrefix("de") || $0.hasPrefix("en") } ?? "en"
    }
    private static func isGerman(_ code: String) -> Bool { code.hasPrefix("de") }
    /// A text in the language this snapshot was written in.
    func text(_ en: String, _ de: String) -> String { Self.localized(language, en, de) }

    /// The counts of each platform from all rows (not only the ten shown).
    static func platformCounts(_ rows: [Project]) -> [PlatformCount] {
        Set(rows.map(\.platform)).sorted().map { p in
            let mine = rows.filter { $0.platform == p }
            return PlatformCount(platform: p, waiting: mine.filter { $0.status == .waiting }.count,
                                 prs: mine.filter { $0.status == .waiting }.map(\.prs).reduce(0, +),
                                 building: mine.filter { $0.status == .building }.count, failed: mine.filter { $0.status == .failed }.count,
                                 commits: mine.filter { $0.status == .waiting }.map(\.commits).reduce(0, +))
        }
    }

    /// A copy for the configurable widget: one platform (nil: all) and/or only failed deploys.
    /// The numbers come from the platform split when the snapshot has one.
    func filtered(platform: String?, onlyFailed: Bool) -> DeploySnapshot {
        var s = self
        s.projects = projects.filter { (platform == nil || $0.platform == platform) && (!onlyFailed || $0.status == .failed) }
        if let platform {
            let c = byPlatform?.first { $0.platform == platform }
            s.waitingProjects = c?.waiting ?? projects.filter { $0.platform == platform && $0.status == .waiting }.count
            s.waitingPRs = c?.prs ?? projects.filter { $0.platform == platform && $0.status == .waiting }.map(\.prs).reduce(0, +)
            s.building = c?.building ?? projects.filter { $0.platform == platform && $0.status == .building }.count
            s.failed = c?.failed ?? projects.filter { $0.platform == platform && $0.status == .failed }.count
            s.waitingCommits = c?.commits ?? projects.filter { $0.platform == platform && $0.status == .waiting }.map(\.commits).reduce(0, +)
        }
        if onlyFailed { s.waitingProjects = 0; s.waitingPRs = 0; s.waitingCommits = 0; s.building = 0 }
        return s
    }

    /// What a failure widget may say. An old snapshot (`stale`) cannot say that nothing failed.
    enum Failures: Equatable { case failed(Int), unknown, none }
    func failures(stale: Bool) -> Failures { failed > 0 ? .failed(failed) : stale ? .unknown : .none }

    /// The next scheduled deploy still ahead of `date`: a time in the past is not "next".
    func upcomingRun(at date: Date) -> NextRun? { nextScheduled.flatMap { $0.at > date ? $0 : nil } }

    /// Equal apart from the time it was written: nothing a widget shows has changed.
    func sameShown(as o: DeploySnapshot) -> Bool {
        var a = self, b = o
        a.at = .distantPast; b.at = .distantPast
        a.validUntil = nil; b.validUntil = nil
        return a == b
    }

    static let fileName = "snapshot.json"
    /// The widget's kind, for a reload of just this widget.
    static let widgetKind = "DeployCenterWaiting"
    /// The "Today" widget's kind: the app reloads only it when only the day's numbers changed.
    static let todayKind = "DeployCenterToday"
    /// The "Mac load" widget's kind: reloaded with "Today", it reads the same part of the snapshot.
    static let macKind = "DeployCenterMac"
    /// The "Backlog" widget's kind and the "Speed mode" control's (Mac).
    static let backlogKind = "DeployCenterBacklog"
    static let speedControlKind = "app.deploycenter.control.speed"
    /// The App Group shared by the Mac app and its widget. It is set at build time
    /// (`DCAppGroup` in Info.plist) so no team id lives in the source.
    static var appGroup: String? {
        #if os(iOS)
        // iOS groups carry no team id: the same name works for every developer account.
        return "group.app.deploycenter"
        #else
        return (Bundle.main.object(forInfoDictionaryKey: "DCAppGroup") as? String).flatMap { $0.isEmpty ? nil : $0 }
        #endif
    }
    static var groupURL: URL? {
        guard let g = appGroup else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g)?.appendingPathComponent(fileName)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    /// Any version that decodes: a newer app may add optional fields, and an older widget still shows
    /// what it knows instead of "Open the app". A change that breaks this must rename a field.
    static func read(_ url: URL? = groupURL) -> DeploySnapshot? { readOutcome(url).snapshot }

    /// Why there is no snapshot to show: no App Group container in this build, no file yet, a file that does not read, or a file that a newer app wrote
    /// (this widget is older than the app and needs the update). The widget says which, instead of always
    /// asking to open the app.
    enum ReadProblem: Equatable { case noContainer, missing, unreadable, appNewer }

    static func readOutcome(_ url: URL? = groupURL) -> (snapshot: DeploySnapshot?, problem: ReadProblem?) {
        guard let url else { return (nil, .noContainer) }
        guard let data = try? Data(contentsOf: url) else { return (nil, .missing) }
        if let s = try? decoder.decode(DeploySnapshot.self, from: data) { return (s, nil) }
        struct Head: Decodable { let version: Int? }
        if let v = (try? decoder.decode(Head.self, from: data))?.version, v > Self.version { return (nil, .appNewer) }
        return (nil, .unreadable)
    }

    /// How much the Smart Stack should raise the widget: 10 for a failed deploy (4 once all failures are over
    /// a day old), 6 for a build that runs longer than 15 minutes, 3 for a project that has waited over a day,
    /// the highest of these, else nil.
    func relevanceScore(at now: Date) -> Float? {
        var scores: [Float] = []
        if failed > 0 {
            // No row or no time: taken as fresh.
            let rows = projects.filter { $0.status == .failed }
            let fresh = rows.isEmpty || rows.contains { r in r.since.map { now.timeIntervalSince($0) < 24 * 3600 } ?? true }
            scores.append(fresh ? 10 : 4)
        }
        if projects.contains(where: { $0.status == .building && ($0.since.map { now.timeIntervalSince($0) > 15 * 60 } ?? false) }) { scores.append(6) }
        if projects.contains(where: { $0.status == .waiting && ($0.since.map { now.timeIntervalSince($0) > 24 * 3600 } ?? false) }) { scores.append(3) }
        return scores.max()
    }

    /// Made-up numbers for the widget gallery, the simulator and screenshots.
    static let sample = DeploySnapshot(
        at: Date(), demo: true, waitingProjects: 3, waitingCommits: 9, waitingPRs: 5, building: 1, failed: 1,
        saving: Saving(before: 3.40, after: 0.62),
        projects: [
            Project(name: "Atlas-214", platform: "Vercel", status: .building, commits: 2, prs: 1, since: Date().addingTimeInterval(-95), message: "Fix the checkout total"),
            Project(name: "Cedar-551", platform: "Render", status: .failed, commits: 1, prs: 0, since: Date().addingTimeInterval(-3600), message: "Bump the worker image"),
            Project(name: "Harbor-307", platform: "Vercel", status: .waiting, commits: 5, prs: 3, since: Date().addingTimeInterval(-86400 * 2), message: "New pricing page"),
            Project(name: "Nova-820", platform: "Vercel", status: .waiting, commits: 3, prs: 2, since: Date().addingTimeInterval(-7200), message: "Dark mode for the docs"),
            Project(name: "Quartz-145", platform: "Render", status: .waiting, commits: 1, prs: 0, since: Date().addingTimeInterval(-600), message: "Log less on start"),
        ],
        today: Today(day: Calendar.current.startOfDay(for: Date()),
                     sessions: .init(running: 4, waiting: 2, done: 3, stopped: 1, cloudOpen: 5, cloudWaiting: 1, cloudStuck: 0),
                     deploys: .init(live: 6, failed: 1), prs: .init(mergedToday: 7, conflicts: 1), mac: .init(level: "green", freeGB: 21, diskFreeGB: 180, thermal: "nominal", checks: 1, checksCap: 3),
                     attention: [
                        .init(kind: .failed, title: "Cedar-551", detail: "Render"),
                        .init(kind: .conflict, title: "Atlas-214#42", detail: "New pricing page"),
                        .init(kind: .waiting, title: "Harbor-307", detail: "Account 2"),
                        .init(kind: .stopped, title: "Nova-820", detail: "usage limit"),
                     ], attentionTotal: 4),
        autopilot: Autopilot(day: Calendar.current.startOfDay(for: Date()), speedOn: true, speedActive: true, openPRs: 14, conflicts: 2,
                             mergedToday: 7, trend: [31, 29, 30, 26, 22, 23, 19, 14], diskFreeGB: 180, diskFullInDays: 21, claudeLimited: false))
}
