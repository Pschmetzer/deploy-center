// Deploy Center for iPhone — Starts, updates and ends the Live Activity of a followed deploy.
// Nothing happens when Live Activities are off for the app. No push: updates only while the app runs.

import ActivityKit
import Foundation

@MainActor
final class LiveDeploy {
    private var activity: Activity<DeployActivity>?
    private var last: String?
    private var lastUpdate = Date.distantPast
    /// The same words are sent again after this long, so the activity does not go stale while the app follows it.
    static let refreshEvery: TimeInterval = 60
    /// Settings: running builds that were started elsewhere get an activity too.
    static let autoKey = "liveForForeignBuilds"
    /// Why iOS refused the last activity, for Settings.
    static var lastError: String? { didSet { lastErrorAt = lastError == nil ? nil : Date() } }
    /// When it came: Settings shows it for a day only (IDEEN-74 ui 1166).
    static var lastErrorAt: Date?
    static var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var started: Bool { activity != nil }

    private static func request(_ attrs: DeployActivity, _ words: String, step: Int? = nil) -> Activity<DeployActivity>? {
        // The MDM's allowLiveActivities off: no deploy on the lock screen or in the Dynamic Island (IDEEN-74 F462).
        guard ManagedConfig.current.liveActivities(user: true) else { return nil }
        do {
            let a = try Activity.request(attributes: attrs, content: content(.running, words, step: step), pushType: nil)
            lastError = nil
            return a
        } catch { lastError = error.localizedDescription; return nil }
    }

    /// Ends the activity at once: its run is shown in the shared one now.
    func dismiss() {
        guard let a = activity else { return }
        activity = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    static func start(_ p: PhoneProject, rollback: Bool) -> LiveDeploy {
        let l = LiveDeploy()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return l }
        // After a cold start of a followed deploy (FollowedRuns) the activity on the lock screen is picked up again, not doubled (IDEEN-12 C21).
        if let old = Activity<DeployActivity>.activities.first(where: { $0.attributes.key == p.key && $0.activityState == .active }) {
            // A failure that was still on the lock screen is over: this is a new run with its own clock.
            guard old.content.state.phase == .failed else {
                l.activity = old
                return l
            }
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
        // With "Lock the app" the lock screen must not show the project name: the title is neutral (the link still opens the project).
        let shown = PhoneStore.hideNames ? L("A deploy", "Ein Deploy") : p.name
        let attrs = DeployActivity(project: shown, platform: p.provider.rawValue, started: Date(), rollback: rollback, german: appIsGerman, key: p.key, domain: PhoneStore.hideNames ? nil : p.domain, commits: rollback ? nil : p.pendingCommits)
        l.activity = request(attrs, PhoneProject.stateWord("queued"), step: rollback ? nil : DeployStep.queued.rawValue)
        return l
    }

    /// "Deploy all" or several builds: one activity for all of them ("3 of 7 live") instead of one per project. No names, no key:
    /// a tap opens the app.
    static func startBatch(total: Int, title: String) -> LiveDeploy {
        let l = LiveDeploy()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return l }
        let attrs = DeployActivity(project: title, platform: "", started: Date(), rollback: false, german: appIsGerman, key: nil, domain: nil)
        l.activity = request(attrs, batchWords(live: 0, failed: 0, total: total))
        return l
    }

    /// The batch in words: how many are live, how many failed (ActivityWords.batch, tested in ios/Tests).
    static func batchWords(live: Int, failed: Int, total: Int) -> String {
        ActivityWords.batch(live: live, failed: failed, total: total)
    }

    /// At launch nothing is followed yet: an activity that is still on the lock screen belongs to a run that
    /// ended with the app (killed, or out of background time) and would say "Building" for hours. Ended now.
    static func endOrphans() {
        // A run the app was following when it was killed is picked up again at launch (PhoneStore.resumeFollowed): its activity stays.
        let keep = Set(FollowedRuns.fresh().map(\.key))
        // A failure stays: it is no run to follow, and `resolveIncidents` ends it.
        for a in Activity<DeployActivity>.activities where a.content.state.phase != .failed && !(a.attributes.key.map(keep.contains) ?? false) {
            Task { await a.end(content(.unknown, L("No longer followed", "Wird nicht mehr verfolgt"), final: true), dismissalPolicy: .immediate) }
        }
    }

    /// When the app comes forward: activities nobody updates any more end ("Status unknown"), see `ActivitySweep`.
    static func sweep(following: Set<String>, building: Set<String>) {
        for a in Activity<DeployActivity>.activities where a.content.state.phase != .failed && ActivitySweep.shouldEnd(key: a.attributes.key, updated: a.content.state.updated, following: following, building: building) {
            Task { await a.end(content(.unknown, L("Status unknown", "Stand unbekannt"), final: true), dismissalPolicy: .immediate) }
        }
    }

    /// After a complete load: a failure whose project is green again ends as "Live again"; one whose project is gone,
    /// at once. `unread`: the hosts that did not answer.
    static func resolveIncidents(_ projects: [PhoneProject], unread: Set<ProviderKind>) {
        for a in Activity<DeployActivity>.activities where a.activityState == .active && a.content.state.phase == .failed {
            guard let key = a.attributes.key else { continue }
            let p = projects.first { $0.key == key }
            switch IncidentActivity.next(hostRead: !unread.contains { $0.rawValue == a.attributes.platform }, listed: p != nil,
                                         failed: p?.failed ?? false, building: p?.building ?? false, canceled: p?.canceled ?? false) {
            case .keep: continue
            case .resolved:
                Task { await a.end(content(.live, L("Live again", "Wieder live"), final: true), dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))) }
            case .gone: Task { await a.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    /// "Close" on the lock screen: that one activity.
    static func end(activityID: String) {
        for a in Activity<DeployActivity>.activities where a.id == activityID {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Ends the activity of one run that is no longer followed.
    static func end(key: String) {
        for a in Activity<DeployActivity>.activities where a.attributes.key == key {
            Task { await a.end(content(.unknown, L("No longer followed", "Wird nicht mehr verfolgt"), final: true), dismissalPolicy: .immediate) }
        }
    }

    /// Every activity at once and without a lock-screen stay: their text names projects (keys removed).
    static func endAll() {
        for a in Activity<DeployActivity>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private static func content(_ phase: DeployActivity.ContentState.Phase, _ words: String, final: Bool = false,
                                expected: TimeInterval? = nil, step: Int? = nil) -> ActivityContent<DeployActivity.ContentState> {
        ActivityContent(state: .init(phase: phase, words: words, updated: Date(), expected: expected, step: step),
                        staleDate: final ? nil : Date().addingTimeInterval(DeployActivity.staleAfter),
                        // A failure stays in front in the Smart Stack and among several activities.
                        relevanceScore: phase == .failed ? 100 : 50)
    }

    /// A new state, or the same one again so that it does not go stale while the app follows it.
    func update(_ words: String, expected: TimeInterval? = nil, step: DeployStep? = nil) {
        guard let a = activity else { return }
        // Not on every poll: a changed text, or the minute's refresh (IDEEN-12 C5).
        let now = Date()
        guard words != last || now.timeIntervalSince(lastUpdate) >= Self.refreshEvery else { return }
        last = words; lastUpdate = now
        inOrder { await a.update(Self.content(.running, words, expected: expected, step: step?.rawValue)) }
    }

    /// The last update or end still on its way: each waits for the one before, so an older state never arrives last.
    private var pending: Task<Void, Never>?

    private func inOrder(_ work: @escaping @MainActor () async -> Void) {
        let before = pending
        pending = Task { await before?.value; await work() }
    }

    /// The end: shown for a quarter of an hour on the lock screen (a failure for an hour), then gone. With `alert` it
    /// lights up and sounds. `incident`: a failed production deploy does not end; it stays until the project is green
    /// (`resolveIncidents`), "Close" is tapped or iOS ends it (after eight hours).
    func finish(_ phase: DeployActivity.ContentState.Phase, _ words: String, alert: Bool = false, about name: String? = nil, incident: Bool = false) {
        guard let a = activity else { return }
        activity = nil
        func text(_ s: String) -> LocalizedStringResource { LocalizedStringResource(String.LocalizationValue(s)) }
        // The lock screen names no project when names are hidden.
        let body = PhoneStore.hideNames ? nil : name
        let config = alert ? AlertConfiguration(title: text(L("Build failed", "Build fehlgeschlagen")),
                                                body: text(body ?? L("Open Deploy Center.", "Deploy Center öffnen.")), sound: .default) : nil
        inOrder {
            let content = Self.content(phase, words, final: true)
            if incident && phase == .failed {
                await a.update(content, alertConfiguration: config)
                return
            }
            if let config {
                await a.update(content, alertConfiguration: config)
                try? await Task.sleep(for: .seconds(2))    // an ended activity leaves the Dynamic Island: let the alert show
            }
            await a.end(content, dismissalPolicy: .after(Date().addingTimeInterval(phase == .failed ? 3600 : 15 * 60)))
        }
    }
}
