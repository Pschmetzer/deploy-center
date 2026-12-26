// Deploy Center — What the Mac hands the iPhone beside the autopilot state: `deploys phone-feed --json` (lib/x-phone-feed.sh) as a
// tolerant Swift model. Every field is optional and unknown fields are ignored, so a newer Mac never breaks an older iPhone;
// a missing part is "unknown", never 0. Only counts, dates, names of projects and domains. Foundation only.

import Foundation

struct PhoneFeed: Codable, Equatable {
    struct Deploys: Codable, Equatable { var day: String?; var total: Int?; var live: Int?; var failed: Int?; var perDay: [Int]?; var failedPerDay: [Int]? }
    /// Costs of 7 days (and 30), from the journal's build minutes and the price per minute (IDEEN-74 M). A sum over a platform
    /// without a price is nil, never 0; `perDayUsd` has 14 days, oldest first; `top` the five dearest projects of 7 days.
    struct Costs: Codable, Equatable { var builds: Int?; var minutes: Double?; var usd: Double?; var priced: Bool?; var complete: Bool?; var days: Int?; var currency: String?; var failedMinutes: Double?; var failedUsd: Double?; var perDayUsd: [Double?]?; var days30: Period?; var prev30: Period? = nil;var top: [CostTop]?; var centers: [String: String]?; var projects30: [CostProject]? = nil }
    struct Period: Codable, Equatable { var builds: Int?; var minutes: Double?; var usd: Double? }
    struct CostProject: Codable, Equatable { var name: String?; var platform: String?; var builds: Int?; var usd: Double? }
    struct CostTop: Codable, Equatable { var name: String?; var center: String?; var builds: Int?; var failed: Int?; var minutes: Double?; var usd: Double?; var failedUsd: Double? }
    struct Budget: Codable, Equatable { var configured: Bool?; var monthlyUsd: Double?; var spentUsd: Double?; var percent: Double?; var over: Bool?; var asOf: String?; var lines: [BudgetLine]?; var linesTotal: Int? }
    /// A project's or a Vercel team's monthly line that is near or over (`deploys project-budget`, `team-budget`).
    struct BudgetLine: Codable, Equatable { var kind: String?; var name: String?; var monthlyUsd: Double?; var projectedUsd: Double?; var percent: Double?; var warning: String? }
    struct Savings: Codable, Equatable { var usd: Double?; var skipped: Int?; var since: String?; var complete: Bool?; var asOf: String? }
    struct Freeze: Codable, Equatable { var configured: Bool?; var closedNow: Bool?; var reason: String?; var changesAt: String?; var nextReason: String? }
    /// `until`: the day (YYYY-MM-DD) the next person takes over; nil when nobody follows or an older Mac.
    struct OnCall: Codable, Equatable { var name: String?; var since: String?; var swap: Bool?; var until: String? = nil }
    struct Claude: Codable, Equatable { var waiting: Int?; var running: Int?; var open: Int?; var done: Int?; var stopped: Int?; var waiting30: Int? = nil; var cloudOpen: Int? = nil }
    struct Domain: Codable, Equatable { var host: String?; var kind: String?; var daysLeft: Int?; var state: String? }
    struct Domains: Codable, Equatable { var problems: Int?; var total: Int?; var list: [Domain]? }
    /// `deploys dns-check` on the Mac: the custom domains that do not point at their host ("elsewhere" or "none"). Never "ok".
    struct DNSRow: Codable, Equatable { var host: String?; var platform: String?; var state: String?; var pointsTo: [String]? }
    struct DNS: Codable, Equatable { var problems: Int?; var total: Int?; var list: [DNSRow]? }
    struct SecretProject: Codable, Equatable { var platform: String?; var name: String?; var found: Int?; var files: [String]? }
    struct Secrets: Codable, Equatable { var found: Int?; var scanned: Int?; var projects: [SecretProject]? = nil }
    /// Observer mode on the Mac: `by` is "env", "file" or "team"; the iPhone should not deploy either (IDEEN-73 62, 63).
    struct ReadOnly: Codable, Equatable { var on: Bool?; var by: String? }
    /// `deploys health --no-ci` on the Mac: 0–100 per project from the journal (IDEEN-74 1080). The worst 20 projects.
    struct HealthRow: Codable, Equatable { var platform: String?; var name: String?; var score: Int?; var rating: String?; var openOutage: Bool? }
    struct Health: Codable, Equatable { var average: Int?; var days: Int?; var openOutages: Int?; var projects: [HealthRow]?; var asOf: String? }
    /// `deploys actions-audit` on the Mac: workflows with `permissions: write-all` (shown as a warning) and actions not pinned to a
    /// commit; counts and repo names, the worst 10 repos in `list`. nil: never read or too old, unknown, never 0.
    struct ActionsRepo: Codable, Equatable { var repo: String?; var writeAll: Int?; var unpinned: Int? }
    struct Actions: Codable, Equatable { var repos: Int?; var unreadable: Int?; var workflows: Int?; var writeAll: Int?; var unpinned: Int?; var list: [ActionsRepo]?; var asOf: String? }

    /// `deploys slo` on the Mac, only with a goal set: each project's deploys and failures of `days` days, the worst 20;
    /// `project` is "Host/name".
    struct SLORow: Codable, Equatable { var project: String?; var deploys: Int?; var failures: Int?; var successPercent: Double?; var met: Bool? }
    struct SLO: Codable, Equatable { var days: Int?; var goalPercent: Double?; var below: Int?; var rows: [SLORow]? }

    /// An open promise of `deploys promise` on the Mac, soonest first: the project and the day (YYYY-MM-DD), never the text.
    struct PromiseRow: Codable, Equatable { var project: String?; var due: String? }

    var format: String?
    var version: Int?
    var at: String?
    var deploys: Deploys?
    var costs: Costs?
    var budget: Budget?
    var savings: Savings?
    var freeze: Freeze?
    var oncall: OnCall?
    var claude: Claude?
    var domains: Domains?
    var dns: DNS?
    var secrets: Secrets?
    var readonly: ReadOnly?
    var health: Health?
    var actions: Actions?
    var slo: SLO?
    var promises: [PromiseRow]? = nil

    static let format = "deploy-center-phone-feed"

    /// nil when the data is not a feed of ours (another JSON, damaged); a newer version still reads.
    static func read(_ data: Data) -> PhoneFeed? {
        guard let f = try? JSONDecoder().decode(PhoneFeed.self, from: data), f.format == format else { return nil }
        return f
    }

    var atDate: Date? { at.flatMap { ISO8601DateFormatter().date(from: $0) } }

    /// Seconds old; nil when the feed has no time.
    func age(now: Date = Date()) -> TimeInterval? { atDate.map { now.timeIntervalSince($0) } }
    /// A feed older than a day is not shown as news.
    static let staleAfter: TimeInterval = 24 * 3600
    func fresh(now: Date = Date()) -> Bool { (age(now: now) ?? .infinity) < Self.staleAfter }
    /// Whether deploys are closed (for all projects) at `date` (IDEEN-73 58). Known up to the window's next change
    /// (`freeze.changesAt`); nil after it, before the feed's own time, or without a freeze part.
    func closed(at date: Date) -> Bool? {
        guard let f = freeze, let now = f.closedNow else { return nil }
        if let t = atDate, date < t { return nil }
        guard let c = f.changesAt else { return now }
        guard let change = ISO8601DateFormatter().date(from: c) else { return nil }
        return date < change ? now : nil
    }

    /// "3 deploys today, 1 failed" as numbers; nil when the Mac did not say, or its count is not of <now>'s day here
    /// (the feed holds for 24 hours, so after midnight it is yesterday's).
    func today(at now: Date = Date(), timeZone: TimeZone = .current) -> (total: Int, failed: Int)? {
        var c = Calendar(identifier: .gregorian); c.timeZone = timeZone
        let p = c.dateComponents([.year, .month, .day], from: now)
        guard let t = deploys?.total, deploys?.day == String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0) else { return nil }
        return (t, deploys?.failed ?? 0)
    }
    /// Half or more of today's deploys failed, from 4 on: an alarm, not a grey side note (the Mac's `HeaderRules.failureAlarm`).
    static func deploysAlarm(total: Int, failed: Int) -> Bool { total >= 4 && failed * 2 >= total }
    /// Domains whose certificate or registration runs out within `days`, soonest first.
    func expiring(within days: Int = 14) -> [Domain] {
        (domains?.list ?? []).filter { ($0.daysLeft ?? Int.max) <= days }.sorted { ($0.daysLeft ?? 0) < ($1.daysLeft ?? 0) }
    }
}

/// When a promised day is due, in words. Days are calendar days where the reader is.
enum PromiseDue {
    /// Days from <now> to <due> (YYYY-MM-DD); negative when it has passed. Nil for a day that is none.
    static func days(_ due: String, now: Date, calendar: Calendar = .current) -> Int? {
        let p = due.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, due.count == 10,
              let day = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])),
              calendar.component(.day, from: day) == p[2] else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day
    }

    /// "due Friday" within a week, "due 8 Jan" after it, "due today" / "due tomorrow", "2 days overdue".
    static func words(_ due: String, now: Date, german: Bool, calendar: Calendar = .current) -> String? {
        guard let n = days(due, now: now, calendar: calendar) else { return nil }
        if n < -1 { return german ? "\(-n) Tage überfällig" : "\(-n) days overdue" }
        if n == -1 { return german ? "seit gestern fällig" : "1 day overdue" }
        if n == 0 { return german ? "heute fällig" : "due today" }
        if n == 1 { return german ? "morgen fällig" : "due tomorrow" }
        guard let day = calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: now)) else { return nil }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: german ? "de_DE" : "en_GB")
        f.dateFormat = n < 7 ? "EEEE" : "d MMM"
        return (german ? "fällig " : "due ") + f.string(from: day)
    }
}
