// Deploy Center for iPhone — What a background refresh has to tell, from the list before and the list now: newly
// failed, live again, newly waiting, queued, waiting for a day, still failing; and when several become one note.
// Pure (PhoneStoreNotes.notifyChanges marks, mutes and posts them): ios/Tests runs it.

import Foundation

enum ChangeEvents {
    typealias Event = (id: String, key: String, text: String)

    /// `recovered`: the projects that had failed and are live again (their incident gets that entry).
    /// A provider with no rows before (a new key, or a run that failed) has nothing to compare with, and one that could
    /// not be read now shows old rows: both are left out.
    static func of(before: [PhoneProject], now projects: [PhoneProject], stale: Set<ProviderKind>, at: Date = Date()) -> (events: [Event], recovered: [String]) {
        let old = Dictionary(before.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let seen = Set(before.map(\.provider))
        let told = projects.filter { seen.contains($0.provider) && !stale.contains($0.provider) }
        var events: [Event] = [], recovered: [String] = []
        // Good news too: a project that failed before and is fine now ("is live again").
        for p in told {
            let o = old[p.key]
            if p.failed && !(o?.failed ?? false) { events.append(("failed:" + p.key, p.key, L("\(p.shownName) failed", "\(p.shownName) fehlgeschlagen"))) }
            else if (o?.failed ?? false) && !p.failed && !p.building && p.liveState != nil {
                events.append(("recovered:" + p.key, p.key, L("\(p.shownName) is live again", "\(p.shownName) ist wieder live")))
                recovered.append(p.key)
            }
            // A build that ran and is now live: the news that a push or deploy is through (IDEEN-12 C22).
            else if (o?.building ?? false) && !p.building && !p.failed && p.liveState != nil && !p.canceled {
                events.append(("live:" + p.key, p.key, L("\(p.shownName) is live", "\(p.shownName) ist live")))
            }
            else if p.group == .waiting && o?.group != .waiting {
                // A migration in a big queue: say so, and that smaller steps are safer (it never stops a deploy).
                let text = DeployWarnings.migrationInBigQueue(p)
                    ? L("\(p.shownName) is waiting: a database migration among many changes. Deploy in parts?",
                        "\(p.shownName) wartet: eine Datenbank-Migration unter vielen Änderungen. In Teilen deployen?")
                    : L("\(p.shownName) is waiting", "\(p.shownName) wartet")
                        + WaitingDetail.text(commits: p.pendingCommits, prs: p.pendingPRs, since: p.oldestPendingAt, now: at)
                events.append(("waiting:" + p.key, p.key, text))
            }
        }
        for p in told where QueueAlarm.stuck(state: p.latestState, since: p.latestAt, now: at) {
            events.append(("queued:" + p.key, p.key, L("\(p.shownName) has been queued for 30 minutes", "\(p.shownName) ist seit 30 Minuten in der Warteschlange")))
        }
        for p in told where p.group == .waiting && StaleWaiting.stale(oldestPendingAt: p.oldestPendingAt, now: at) {
            events.append(("stale:" + p.key, p.key, L("\(p.shownName) has waited for over a day", "\(p.shownName) wartet seit über einem Tag")))
        }
        for p in told where FailureReminder.due(failed: p.failed, since: p.latestAt, now: at) {
            events.append(("reminder:" + p.key, p.key, L("\(p.shownName) is still failing", "\(p.shownName) schlägt weiter fehl")))
        }
        return (events, recovered)
    }

    /// The one note that stands for all of them, or nil when each gets its own: more than three, failures close
    /// together (`burst`: how many within a few minutes), or several while names are hidden. On call each failure
    /// stays its own. `hiddenBody` says how many failed, never which.
    static func summary(_ events: [Event], burst: Int, onCall: Bool, hideNames: Bool) -> (text: String, hiddenBody: String?)? {
        let failures = events.filter { $0.id.hasPrefix("failed:") }.count
        let combine = !onCall && (burst >= FailureBurst.threshold || (hideNames && events.count > 1))
        guard events.count > 3 || combine else { return nil }
        let more = events.count - 3
        let head = burst >= FailureBurst.threshold ? L("\(burst) failures in 5 minutes: ", "\(burst) Fehler in 5 Minuten: ") : ""
        let tail = more > 0 ? " · " + L("+\(more) more", "+\(more) weitere") : ""
        let count = max(burst, failures)
        let hidden = count > 1 ? L("\(count) projects failed. Open the app.", "\(count) Projekte fehlgeschlagen. App öffnen.") : nil
        return (head + events.prefix(3).map(\.text).joined(separator: " · ") + tail, hidden)
    }
}
