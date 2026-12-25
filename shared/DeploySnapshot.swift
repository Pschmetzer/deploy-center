// Deploy Center — The small picture the Mac app hands to its widgets and the iOS companion.
// Foundation only: the Mac app, the widget extension and the iOS app all compile this file.

import Foundation

struct DeploySnapshot: Codable, Equatable {
    struct Saving: Codable, Equatable {
        let before: Double   // average build cost a day before auto-deploy was turned off
        let after: Double    // and since, whole days only
        var month: Double { max(0, before - after) * 30 }
        /// What the ledger says was saved in all, and since which day ("yyyy-MM-dd"); nil without a whole figure.
        var total: Double? = nil
        var since: String? = nil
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
        /// The label of the account the project belongs to, when the Mac reads more than one (ideas 74 A20). Last and optional.
        var account: String? = nil
        /// iPhone: an incident on this project is open since then (IDEEN-74 1066). Last and optional.
        var incidentSince: Date? = nil
        /// Who looks after the project (the Mac's owners.json, ideas 74 B107). Last and optional.
        var owner: String? = nil
        var hasDomain: Bool? = nil    // iPhone: production has a domain (the widget's filter); only the fact, never the name
        var id: String { key ?? (platform + "/" + name) }
    }

    struct PlatformCount: Codable, Equatable {
        let platform: String      // "Vercel", "Render", …
        var waiting: Int          // projects
        var prs: Int
        let building: Int
        let failed: Int
        /// Commits of the waiting projects. Nil from older apps; last and optional so those still decode.
        var commits: Int? = nil
        /// Rows of this platform. Nil from older apps.
        var rows: Int? = nil
    }

    /// 2: the optional `team` and `widgetPolicy` blocks (shared/DeploySnapshotTeam.swift). A reader of 1 decodes 2 (it skips them).
    static let version = 2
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
    var saving: Saving?
    /// Building and failed first, then waiting by the number of PRs. The Mac writes at most ten, the iPhone all that fit (capped()).
    var projects: [Project]
    /// "en" or "de": the language the Mac app shows, so its widgets match it. Nil from older apps.
    var language: String? = nil
    /// false: the iOS app has no account yet, so "nothing waits" would not be true. Nil from the Mac.
    var connected: Bool? = nil
    /// iPhone: the keys may be read while the app is in the background, so "Check now" works without opening it.
    var readsInBackground: Bool? = nil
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
    /// apps and with "Lock the app". Last and optional.
    var catalog: [Ref]? = nil
    /// A provider refused a key: widgets show a lock. Nil from the Mac and from older apps.
    var keyRefused: Bool? = nil

    /// Projects whose live deploy is the newest commit and healthy ("12 projects up to date"). Nil from the Mac, from
    /// older apps and when not counted. Last and optional.
    var upToDate: Int? = nil
    /// One platform name for each project whose branch state could not be read: "nothing waits" would not be true for
    /// them. Nil from older apps. Last and optional.
    var unknownOn: [String]? = nil
    var unknownCount: Int { unknownOn?.count ?? 0 }
    /// Hosts that could not be read and have no row left: nothing is known of them, so no widget may say "nothing
    /// failed" or "nothing waits". Nil from the Mac.
    var unread: [String]? = nil
    var allRead: Bool { unread?.isEmpty != false }
    /// When the most recent project went live ("Last deployed 2 h ago"). Nil when unknown. Last and optional.
    var liveAt: Date? = nil
    /// Every planned deploy ahead (deploy windows, timers, `deploy-at`), oldest first, for the change calendar
    /// (IDEEN-74 L 899, 900). Nil from older apps, which only write `nextScheduled`. Last and optional; only shown.
    var scheduled: [NextRun]? = nil
    /// The iPhone's role code (Roles.Role: viewer, emergency …), so a widget shows a lock instead of a deploy button
    /// (ideas 74 B159). Nil from the Mac and older apps: no limit known. Last and optional.
    var role: String? = nil
    /// Whether a widget may offer deploying (it still only opens the app's question).
    var widgetMayDeploy: Bool { role.map { ["releaseManager", "deployer", "admin"].contains($0) } ?? true }
    /// The team's rules as the Mac read them (role, freeze, window, on call, budgets, approvals …), with their age. Last and optional.
    var team: Team? = nil
    /// What widgets may show (names, commits, costs), set by the app from its own and the MDM's settings. Last and optional.
    var widgetPolicy: WidgetPolicy? = nil
    /// Set by filtered() when the list lacks projects, so a filter cannot say that one is not there. Never written to the file.
    var cutShort: Bool? = nil
    var listsAll: Bool { projects.count >= rowTotal }
    /// A filter found no row in a cut list: the project may only be missing from it.
    var notListed: Bool { cutShort == true && projects.isEmpty }
    /// Mac: until when `deploys freeze` (window.json) closes production deploys, so the iPhone keeps the same freeze.
    /// Nil: open, or an older app. Last and optional; the iPhone only shows it and refuses, nothing here starts a deploy.
    var freezeUntil: Date? = nil
    /// iPhone: build costs of 7 days in USD from the Mac's feed; nil when unknown or hidden. Last and optional.
    var weekUsd: Double? = nil
    /// iPhone: how busy the paired Mac is, for the "Mac" widget. Nil from the Mac and without the link. Last and optional.
    var macState: MacState? = nil
    /// Every row, also those `projects` does not list. A broken project with new commits is one row but counts as
    /// waiting and as failed, so the counts cannot be added up. Nil from older apps. Last and optional.
    var total: Int? = nil
    var rowTotal: Int { total ?? waitingProjects + building + failed }
    /// Set by `filtered` for the widget that shows only failed deploys: its waiting numbers are not zero, they are left out.
    var onlyFailed: Bool? = nil
    /// iPhone, from the Mac's feed (PhoneWidgets.swift): the next certificate to run out, deploys a day of the last week,
    var tls: TLSNote? = nil
    var week: [Int]? = nil
    var frozen: Bool? = nil    // closed or open just now; nil: unknown

    struct Ref: Codable, Equatable {
        let key: String, name: String, platform: String
        /// The branch state could not be read: without a row it is still not up to date.
        var unknown: Bool? = nil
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
        /// How busy the Mac is (DeploySnapshotMac.swift): only in what goes to the paired iPhone. Nil from older apps.
        var mac: MacState? = nil
        /// Failed projects an autofix is working on, keyed as `risks`. Nil from older apps and when none is.
        var autofixing: [String]? = nil

        func mergedToday(at date: Date, calendar: Calendar = .current) -> Int? {
            calendar.isDate(day, inSameDayAs: date) ? mergedToday : nil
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
                                 commits: mine.filter { $0.status == .waiting }.map(\.commits).reduce(0, +), rows: mine.count)
        }
    }

    /// The same with the waiting numbers counted as the total counts them (one repo's commits and PRs once, a broken
    /// project with new commits too): the rows alone cannot say that.
    static func platformCounts(_ rows: [Project], waiting: (String) -> (projects: Int, commits: Int, prs: Int)) -> [PlatformCount] {
        platformCounts(rows).map { c in
            var c = c
            let w = waiting(c.platform)
            c.waiting = w.projects; c.commits = w.commits; c.prs = w.prs
            return c
        }
    }

    /// A copy for the configurable widget: one platform (nil: all) and/or only failed deploys.
    /// The numbers come from the platform split when the snapshot has one.
    func filtered(platform: String?, onlyFailed: Bool) -> DeploySnapshot {
        var s = self
        s.projects = projects.filter { (platform == nil || $0.platform == platform) && (!onlyFailed || $0.status == .failed) }
        if let platform {
            s.unread = unread?.filter { $0 == platform }
            let c = byPlatform?.first { $0.platform == platform }
            s.waitingProjects = c?.waiting ?? projects.filter { $0.platform == platform && $0.status == .waiting }.count
            s.waitingPRs = c?.prs ?? projects.filter { $0.platform == platform && $0.status == .waiting }.map(\.prs).reduce(0, +)
            s.building = c?.building ?? projects.filter { $0.platform == platform && $0.status == .building }.count
            s.failed = c?.failed ?? projects.filter { $0.platform == platform && $0.status == .failed }.count
            s.waitingCommits = c?.commits ?? projects.filter { $0.platform == platform && $0.status == .waiting }.map(\.commits).reduce(0, +)
            s.total = c?.rows; s.saving = nil; s.weekUsd = nil   // totals over everything, not of this part
        }
        if onlyFailed { s.onlyFailed = true; s.waitingProjects = 0; s.waitingPRs = 0; s.waitingCommits = 0; s.building = 0; s.unknownOn = nil; s.total = s.failed; s.saving = nil; s.weekUsd = nil }
        // Judged by the filtered numbers: a platform listed in full is not cut because another one is.
        s.cutShort = s.listsAll ? nil : true
        return s
    }

    /// What a failure widget may say. An old snapshot (`stale`) cannot say that nothing failed.
    enum Failures: Equatable { case failed(Int), unknown, none }
    func failures(stale: Bool) -> Failures { failed > 0 ? .failed(failed) : stale || !allRead ? .unknown : .none }
    /// What the "only failed" widget says in place of the waiting numbers (under the big number when there is one).
    func failureLine(stale: Bool) -> String {
        switch failures(stale: stale) {
        case .failed: text("failed", "fehlgeschlagen")
        case .unknown: stale ? text("Out of date: open the app", "Veraltet: App öffnen")
            : text("Not everything was read: open the app", "Nicht alles gelesen: App öffnen")
        // A cut list with a name filter counts only the listed rows: none found is not "nothing failed".
        case .none: notListed ? text("Not in the short list: open the app", "Nicht in der Kurzliste: App öffnen")
                               : text("Nothing failed", "Nichts fehlgeschlagen")
        }
    }

    /// Added to what VoiceOver reads: the header's orange "old:" is not part of that sentence otherwise. Empty where the
    /// failure line already says it.
    func spokenAge(stale: Bool) -> String {
        stale && !(onlyFailed == true && failed == 0) ? text(", out of date", ", veraltet") : ""
    }

    /// Equal apart from the time it was written: nothing a widget shows has changed.
    func sameShown(as o: DeploySnapshot) -> Bool {
        var a = self, b = o
        a.at = .distantPast; b.at = .distantPast
        a.validUntil = nil; b.validUntil = nil
        return a == b
    }

    static let fileName = "snapshot.json"
    /// The largest snapshot a widget reads (2 MB; a list of hundreds of projects is far below it).
    static let maxBytes = 2 * 1024 * 1024
    /// The widget's kind, for a reload of just this widget.
    static let widgetKind = "DeployCenterWaiting"
    /// The "Today" widget's kind: the app reloads only it when only the day's numbers changed.
    static let todayKind = "DeployCenterToday"
    /// The "Mac load" widget's kind: reloaded with "Today", it reads the same part of the snapshot.
    static let macKind = "DeployCenterMac"
    /// The iPhone's "Mac" widget.
    static let macStateKind = "DeployCenterMacState"
    /// The "Backlog" widget's kind and the "Speed mode" control's (Mac).
    static let backlogKind = "DeployCenterBacklog"
    static let speedControlKind = "app.deploycenter.control.speed"
    static let speedStateControlKind = "app.deploycenter.ios.control.speed"
    /// The "Claude" and "Codex" widgets read the day's numbers too: reloaded with "Today".
    static let claudeKind = "DeployCenterClaude"
    static let codexKind = "DeployCenterCodex"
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
        #if os(Linux)
        _ = g; return nil   // no App Groups: ios/Tests/team-rules.sh compiles this file on Linux
        #else
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g)?.appendingPathComponent(fileName)
        #endif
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
        // Only the snapshot crosses into the widgets, and never a file larger than maxBytes (IDEEN-74 I713): whatever
        // wrote a larger one, a widget has little memory.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { return (nil, .unreadable) }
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
}
