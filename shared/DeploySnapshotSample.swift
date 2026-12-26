import Foundation

extension DeploySnapshot {
    /// Three made-up hours for the "Mac load" widget: a busy stretch and one without a reading.
    private static let sampleMacHistory: [Today.Mac.Step] = {
        let loads: [Double] = [0.5, 0.6, 0.6, 0.9, 1.4, 1.9, 1.6, 1.2, 0, 0, 0.6, 0.9, 1.3, 1.1, 0.8, 0.6, 0.5, 0.7]
        return loads.map { l -> Today.Mac.Step in
            l == 0 ? Today.Mac.Step() : Today.Mac.Step(level: l > 1 ? "yellow" : "green", load: l)
        }
    }()
    /// Made-up numbers for the widget gallery, the simulator and screenshots.
    static let sample: DeploySnapshot = {
        var s = base
        s.upToDate = 7
        s.liveAt = Date().addingTimeInterval(-1800)
        s.weekUsd = 4.20
        s.frozen = false
        s.team = Team(at: Date(), onCall: "Alex", onCallUntil: Date().addingTimeInterval(86400 * 4))
        s.tls = TLSNote(days: 6, host: "shop.example", at: Date())
        s.week = [4, 7, 3, 9, 5, 2, 6]
        s.promise = PromiseNote(due: ISO8601DateFormatter().string(from: Date().addingTimeInterval(86400 * 3)).prefix(10).description, project: "Harbor-307")
        return s
    }()
    private static let base = DeploySnapshot(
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
                     deploys: .init(live: 6, failed: 1), prs: .init(mergedToday: 7, conflicts: 1), mac: .init(level: "green", freeGB: 21, diskFreeGB: 180, thermal: "nominal", checks: 1, checksCap: 3, swapUsedGB: 1, loadPerCore: 0.7, celsius: 58, history: sampleMacHistory),
                     attention: [
                        .init(kind: .failed, title: "Cedar-551", detail: "Render"),
                        .init(kind: .conflict, title: "Atlas-214#42", detail: "New pricing page"),
                        .init(kind: .waiting, title: "Harbor-307", detail: "Account 2"),
                        .init(kind: .stopped, title: "Nova-820", detail: "usage limit"),
                     ], attentionTotal: 4),
        autopilot: Autopilot(day: Calendar.current.startOfDay(for: Date()), speedOn: true, speedActive: true, openPRs: 14, conflicts: 2,
                             mergedToday: 7, trend: [31, 29, 30, 26, 22, 23, 19, 14], diskFreeGB: 180, diskFullInDays: 21, claudeLimited: false),
        macState: MacState(level: "yellow", waitingChecks: 2, at: Date()))
}
