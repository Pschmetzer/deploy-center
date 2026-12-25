// Deploy Center for iPhone — Made-up pull requests, previews and build time for the demo mode.

import Foundation

extension DemoData {
    static func pulls(_ p: PhoneProject) -> [OpenPull] {
        [OpenPull(number: 42, title: "Faster start", author: "sam", checks: .passed),
         OpenPull(number: 41, title: "Tidy the tests", author: "kim", draft: true, checks: .running)]
    }
    static func previews(now: Date = Date()) -> [PreviewDeploy] {
        [PreviewDeploy(id: "demo-preview", url: URL(string: "https://preview.example.com")!, branch: "new-header",
                       title: "New header", at: now.addingTimeInterval(-3600))]
    }
    static func usage() -> BuildUsage { BuildUsage(seconds: ["Atlas-214": 1260, "Harbor-307": 780, "Nova-820": 240], builds: 19, failed: 2) }
    static func usageLastMonth() -> BuildUsage { BuildUsage(seconds: ["Atlas-214": 1800, "Harbor-307": 960], builds: 24, failed: 3) }
}

extension DemoData {
    /// A made-up phone feed (made-up names and numbers), so the list card has something to show.
    static func feed(now: Date = Date()) -> PhoneFeed {
        var f = PhoneFeed(format: PhoneFeed.format, version: 1, at: ISO8601DateFormatter().string(from: now))
        f.deploys = .init(day: Incident.day(now, .current), total: 6, live: 5, failed: 1, perDay: [1, 0, 2, 3, 1, 0, 0, 2, 4, 1, 3, 2, 5, 6], failedPerDay: nil)
        f.freeze = .init(configured: true, closedNow: false, reason: nil, changesAt: nil, nextReason: "Friday afternoon")
        f.oncall = .init(name: "team-web", since: nil, swap: false)
        f.budget = .init(configured: true, monthlyUsd: 50, spentUsd: 42.5, percent: 85, over: false, asOf: nil)
        f.domains = .init(problems: 1, total: 2, list: [.init(host: "atlas.example.com", kind: "tls", daysLeft: 6, state: "warn")])
        f.dns = .init(problems: 1, total: 2, list: [.init(host: "cedar.example.com", platform: "render", state: "elsewhere", pointsTo: ["vercel"])])
        f.claude = .init(waiting: 1, running: 2, open: 3, done: 4, stopped: 0)
        f.slo = .init(days: 30, goalPercent: 99, below: 1, rows: [.init(project: "Vercel/Atlas-214", deploys: 48, failures: 2, successPercent: 96, met: false),
                                                                 .init(project: "Render/Harbor-307", deploys: 250, failures: 1, successPercent: 99.6, met: true)])
        f.savings = .init(usd: 36.4, skipped: 120, since: nil, complete: true, asOf: nil)
        return f
    }
    /// Made-up notification history for the demo mode: never written to the device.
    static func inbox(now: Date = Date()) -> NoteInbox {
        var b = NoteInbox()    // oldest first, as they come in
        b.add(noteId: "waiting:vercel/Harbor-307", text: L("Harbor-307 is waiting", "Harbor-307 wartet"), project: "vercel/Harbor-307", at: now.addingTimeInterval(-90000))
        b.add(noteId: "live:vercel/Nova-820", text: L("Nova-820 is live", "Nova-820 ist live"), project: "vercel/Nova-820", at: now.addingTimeInterval(-7200))
        b.add(noteId: "failed:render/Cedar-551", text: L("Cedar-551 failed", "Cedar-551 fehlgeschlagen"), project: "render/Cedar-551", at: now.addingTimeInterval(-3600))
        b.entries[2].read = true
        return b
    }
}

/// Three made-up accounts for the demo and screenshots (ideas 74 A42): two of them have a project named "shop", so the
/// separation by key is visible. No real names.
enum DemoAccounts {
    static func accounts(now: Date = Date()) -> [Account] {
        [Account(provider: "vercel", id: "demoa001", label: "Client North", team: "team_demoNorth", color: "#2F6FDB",
                 lastUsed: now, login: "demo-dev", role: "MEMBER", keySavedAt: now.addingTimeInterval(-20 * 86_400)),
         Account(provider: "vercel", id: "demob002", label: "Client South", team: "team_demoSouth", color: "#C2410C", company: true,
                 lastUsed: now.addingTimeInterval(-3 * 86_400), login: "demo-dev", role: "VIEWER", keySavedAt: now.addingTimeInterval(-70 * 86_400)),
         Account(provider: "render", id: "democ003", label: "Own", color: "#15803D", lastUsed: now.addingTimeInterval(-61 * 86_400),
                 login: "demo-dev", role: "admin", keySavedAt: now.addingTimeInterval(-100 * 86_400))]
    }

    /// Two "shop" projects in two teams, and one service of the own account.
    static func projects() -> [(account: String, project: PhoneProject)] {
        [("demoa001", PhoneProject(provider: .vercel, id: "prj_demoNorthShop", name: "shop")),
         ("demob002", PhoneProject(provider: .vercel, id: "prj_demoSouthShop", name: "shop")),
         ("democ003", PhoneProject(provider: .render, id: "srv-demoapi", name: "api"))]
    }
}
