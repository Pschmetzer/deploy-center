// Deploy Center for iPhone — The state of PhoneStore: deploy histories, build logs and failure causes (read only).

import Foundation
import LocalAuthentication
import Network
import UIKit
import UserNotifications
import WidgetKit

@MainActor
extension PhoneStore {
    // MARK: History and build logs (read only)

    /// `quiet`: a failure is not shown as a toast (the caller only wants the numbers, e.g. the typical build time).
    /// Offline or failing, the last list read is returned (metadata only: ids, states, times, commit titles), not nothing.
    /// `limit`: how many deploys are asked for ("Load more" in the history asks for more than the usual 15).
    func history(_ p: PhoneProject, quiet: Bool = false, limit: Int = 15, failed: ((Error) -> Void)? = nil) async -> [DeployRecord]? {
        if demo { return DemoData.history(p) }
        do {
            let r: [DeployRecord]
            switch p.provider {
            case .vercel: r = try await vercel().history(p, limit: limit)
            case .render: r = try await Render(key: token(.render) ?? "").history(p, limit: limit)
            }
            HistoryCache.save(r, for: p.key)
            return r
        } catch {
            failed?(error)
            if let old = HistoryCache.load(p.key) { return old }
            if !quiet { say(describe(error, p.provider), error: true) }
            return nil
        }
    }

    /// The log of one deploy (else the newest attempt), masked before it is kept, shown or copied.
    /// Not masked means not shown: the raw text is never returned.
    func buildLog(_ p: PhoneProject, _ d: DeployRecord?) async -> BuildLog {
        let wanted = d?.id ?? p.latestId
        // Offline the saved copy at once, not after a minute of waiting for a connection.
        if !demo, offline, let saved = LogCache.load(p.key, deploy: wanted) { return saved }
        var read = d?.id ?? p.latestId
        let raw: [String]
        do {
            if demo { raw = DemoData.log(p) } else {
                switch p.provider {
                case .vercel:
                    guard let id = d?.id ?? p.latestId else { return .init(problem: L("No deploy to read.", "Kein Deploy zum Lesen.")) }
                    raw = try await vercel().buildLog(id)
                case .render:
                    let r = Render(key: token(.render) ?? "")
                    var pick = d
                    if pick == nil { pick = try await r.history(p, limit: 1).first }
                    guard let d = pick else {
                        return .init(problem: L("No deploy to read.", "Kein Deploy zum Lesen."))
                    }
                    read = d.id
                    raw = try await r.buildLog(p, d)
                }
            }
        } catch { return LogCache.load(p.key, deploy: wanted) ?? .init(problem: describe(error, p.provider)) }
        // A dozen patterns over thousands of lines: not on the main thread.
        guard let masked = await Task.detached(priority: .userInitiated, operation: { LogMask.mask(raw) }).value else {
            return .init(problem: L("The log cannot be masked on this device, so it is not shown.",
                                    "Das Log kann auf diesem Gerät nicht maskiert werden, daher wird es nicht gezeigt."))
        }
        if masked.isEmpty { return .init(problem: L("\(p.provider.rawValue) has no log lines for this deploy.", "\(p.provider.rawValue) hat keine Log-Zeilen zu diesem Deploy.")) }
        let ex = LogMask.excerpt(masked)
        let log = BuildLog(lines: ex.lines, errorAt: ex.errorAt, full: String(masked.joined(separator: "\n").suffix(60_000)))
        if !demo, ex.errorAt != nil, d?.failed ?? p.failed, let read { LogCache.save(log, project: p.key, deploy: read) }
        return log
    }

    func vercel() async throws -> Vercel {
        let v = token(.vercel) ?? ""
        return Vercel(token: v, team: try await vercelTeam(v).id)
    }

    /// The client a deploy or rollback of <p> goes out with: only in the team its row was read from. A reload during Face ID
    /// or the undo wait may resolve another one (the MDM took the preset team away).
    func vercel(for p: PhoneProject) async throws -> Vercel {
        let c = try await vercel()
        guard c.team == p.owner else {
            throw APIError(status: 0, message: L("The Vercel team of \(p.shownName) changed. Nothing was started; refresh and try again.",
                                                 "Das Vercel-Team von \(p.shownName) hat sich geändert. Es wurde nichts gestartet; aktualisiere und versuche es noch einmal."))
        }
        return c
    }

    func status(_ p: PhoneProject, _ id: String) async throws -> String {
        switch p.provider {
        case .vercel: try await vercel().status(id)
        case .render: try await Render(key: token(.render) ?? "").status(p, id)
        }
    }

    /// Polls (every 6 s, later 15 s and 30 s, see PollEvery) until the deploy ends, at most an hour. When the app goes to the
    /// background meanwhile, iOS gives it some more time (and on iOS 26 a progress in the system),
    /// and the end comes as a notification.
    func follow(_ p: PhoneProject, _ id: String, since: Date? = nil, rollback: Bool = false, limit: TimeInterval = FollowedRuns.maxAge,
                        byTarget: Bool = false, sha: String? = nil, check: (() async throws -> String)? = nil) async {
        deployIds[p.key] = rollback ? nil : id
        running[p.key] = rollback ? "rollback" : "queued"
        // Kept while this loop runs: an app that is killed meanwhile follows the deploy again at its next launch.
        FollowedRuns.add(key: p.key, id: id, rollback: rollback, byTarget: byTarget, sha: sha, now: since ?? Date())
        // Cleared when this follow ends, however it ends: a cancel mark that was never used (the deploy finished first)
        // must not make a later canceled build of this project look like the person's own cancel.
        defer { FollowedRuns.remove(p.key); userCanceled.remove(p.key) }
        let keep = KeepAlive.start(title: rollback ? L("Rolling back \(p.shownName)", "\(p.shownName) wird zurückgerollt") : L("Deploying \(p.shownName)", "\(p.shownName) wird deployt"),
                                   subtitle: p.provider.rawValue)
        let live = activity(p, rollback: rollback)
        // After a restart the clock goes on where it was: progress and the 20 minutes do not begin again.
        let start = min(since ?? Date(), Date()), end = start.addingTimeInterval(limit)
        // The usual build time of this project, from its history: the progress bar is not a guess of five minutes.
        // Read beside the first wait, so that the first look at the build does not wait for it.
        async let past = history(p, quiet: true)
        var outcome: String?, ok = false, failed = false, replaced = false, lastError: String?
        var canceledByUser = false, canceledByOthers = false
        // The person may never have been asked: the end of this deploy is reported to them in the background.
        // The system question comes after our own sentence (an alert in the window), not in the middle of the deploy.
        if await Notes.needsAsk, !UserDefaults.standard.bool(forKey: "notesAskDeclined") { askNotes = true }
        // One more look when the time is up: an app that was held back a long while reads the state before giving up.
        var last = false
        while !last && !Task.isCancelled {
            last = Date() >= end
            if !last { try? await Task.sleep(for: .seconds(PollEvery.seconds(elapsed: Date().timeIntervalSince(start)))) }
            // Strict protection: nothing is asked while the app is away; the follow goes on when it is open again.
            while !Keychain.mayRead(inBackground: UIApplication.shared.applicationState == .background) && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
            }
            // Offline: nothing to ask until the network is back (or the time is up).
            while offline && Date() < end && !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            if Task.isCancelled { break }
            last = last || Date() >= end
            let s: String
            do { s = try await (check ?? { try await self.status(p, id) })().lowercased() }
            catch {
                switch PollFailure.decide(error, elapsed: Date().timeIntervalSince(start)) {
                case .stop:
                    // A refused key (401, 403) or a deploy that is gone will not get better in 20 minutes of polling.
                    outcome = "\(p.shownName): " + describe(error, p.provider)
                case .wait(let s):
                    // Rate limited: keep quiet until the limit is free (at most to the end of this follow).
                    lastError = explain(error)
                    if last { break }
                    try? await Task.sleep(for: .seconds(min(s, max(0, end.timeIntervalSinceNow))))
                    continue
                case .retry:
                    lastError = explain(error)
                    if last { break }
                    continue
                }
                break
            }
            lastError = nil
            if !rollback { running[p.key] = s }
            // The usual build time of this project, from its history: the progress bar is not a guess of five minutes.
            let typical = BuildTime.typical((await past) ?? [])
            keep.update(PhoneProject.stateWord(s), fraction: BuildTime.fraction(elapsed: Date().timeIntervalSince(start), typical: typical))
            live?.update(rollback ? PhoneProject.stateWord("rollback") : PhoneProject.stateWord(s) + ActivityWords.usual(typical), expected: typical, stage: rollback ? nil : DeployStage.of(s))
            if ["ready", "live", "succeeded"].contains(s) {
                // After an Instant Rollback a ready deploy keeps no domain until one is promoted (Vercel docs).
                if !rollback, p.provider == .vercel, await stagedOnly(id) {
                    outcome = L("\(p.shownName) is built but not live: after a rollback, Vercel keeps the old deploy until you promote this one in the dashboard.",
                                "\(p.shownName) ist gebaut, aber nicht live: Nach einem Zurückrollen behält Vercel den alten Deploy, bis du diesen im Dashboard beförderst.")
                    failed = true; break
                }
                ok = true
                outcome = rollback ? L("\(p.shownName) is rolled back.", "\(p.shownName) ist zurückgerollt.") : L("\(p.shownName) is live.", "\(p.shownName) ist live.")
                break
            }
            // Render: a newer deploy took over ("deactivated"). Not a failure of this one.
            if s == "deactivated" && !rollback {
                outcome = "\(p.shownName): \(PhoneProject.stateWord(s))"; replaced = true; break
            }
            // The person canceled it here: that is what they wanted, not a failure.
            if ["cancelled", "canceled"].contains(s) && userCanceled.contains(p.key) {
                userCanceled.remove(p.key)
                outcome = L("Build of \(p.shownName) canceled.", "Build von \(p.shownName) abgebrochen."); canceledByUser = true; break
            }
            // Canceled in the dashboard or by a colleague: neutral like `DeployRule.failed`, not a red failure.
            if !rollback && ["cancelled", "canceled"].contains(s) {
                outcome = L("Build of \(p.shownName) was canceled by someone else.", "Build von \(p.shownName) wurde von jemand anderem abgebrochen.")
                canceledByOthers = true; break
            }
            if PhoneProject.failedStates.contains(s) || ["deactivated", "cancelled", "canceled"].contains(s) {
                outcome = "\(p.shownName): \(PhoneProject.stateWord(s))"; failed = true
                if s == "blocked" {
                    var why: String?
                    if !Self.hideNames { why = try? await vercel().blockReason(id) }
                    outcome! += L(". Check that the commit email has access to the Vercel team.", ". Prüfe, ob die Commit-E-Mail Zugang zum Vercel-Team hat.") + (why.map { " " + $0 } ?? "")
                }
                break
            }
        }
        let text = outcome ?? L("\(p.shownName): no final state after \(Int(limit / 60)) minutes. Check it on \(p.provider.rawValue).",
                                "\(p.shownName): nach \(Int(limit / 60)) Minuten kein Endstand. Prüfe es bei \(p.provider.rawValue).")
            + (lastError.map { " (\($0))" } ?? "")
        say(text, error: !ok && !replaced && !canceledByUser && !canceledByOthers, project: p.key, success: ok)
        lastOwn[p.key] = (text.replacingOccurrences(of: "\(p.shownName): ", with: ""), ok, Date(), id)
        keep.finish(success: ok || canceledByUser || canceledByOthers)
        let away = UIApplication.shared.applicationState != .active
        // A failed build lights up the lock screen.
        live?.finish(ok ? .live : canceledByUser || canceledByOthers ? .unknown : failed ? .failed : .unknown,
                    ok ? (rollback ? ActivityWords.rolledBack(to: sha) : L("Live", "Live")) : canceledByUser || canceledByOthers ? L("Canceled", "Abgebrochen")
                       : failed ? text.replacingOccurrences(of: "\(p.shownName): ", with: "")
                       : L("No final state", "Kein Endstand"),
                    alert: failed && away, about: p.shownName)
        batchEnded(p.key, ok: ok)
        // One note per project replaces the last good news; an end that is not good stays (it has its own id).
        // A cancel the person made themselves needs none.
        if away && !canceledByUser {
            let mayRead = Keychain.mayRead(inBackground: true)
            let cause = mayRead && failed && !rollback ? await noteCause(p, DeployRecord(id: id, state: "ERROR", at: start, finishedAt: Date()), until: Date().addingTimeInterval(5)) : nil
            let refusal = mayRead && failed ? await redeployRefusal(p, until: Date().addingTimeInterval(5)) : nil
            await Notes.post(text, project: p.key, projectName: p.shownName, id: ok || replaced || canceledByOthers ? nil : (failed ? "failed:" : "deploy-") + "\(p.key)-\(Int(Date().timeIntervalSince1970))", detail: cause,
                             sha: p.foreignRepo ? nil : p.headSha, refusal: refusal)
        }
        if Keychain.mayRead(inBackground: UIApplication.shared.applicationState == .background) { await reload() }
    }

    /// True when the ready deploy still has no production traffic after about 30 s. READY and the domain
    /// assignment are separate steps, so one look right after READY could be too early.
    func stagedOnly(_ id: String) async -> Bool {
        for attempt in 0..<6 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(6)) }
            guard let s = try? await vercel().readySubstate(id) else { return false }   // unknown: do not alarm
            if s.uppercased() != "STAGED" { return false }
        }
        return true
    }

    /// The first error line and the likely cause, for a failure note. Nil when names are hidden (a log names
    /// things), when the log has nothing to say or does not come before `until` (the background time is short).
    func noteCause(_ p: PhoneProject, _ record: DeployRecord?, until: Date) async -> String? {
        let left = until.timeIntervalSinceNow
        guard !Self.hideNames, left > 0 else { return nil }
        return await withTaskGroup(of: String?.self) { g in
            g.addTask {
                let log = await self.buildLog(p, record)    // masked, or no lines at all
                return NoteCause.line(lines: log.lines, errorAt: log.errorAt, german: appIsGerman)
            }
            g.addTask { try? await Task.sleep(for: .seconds(left)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    func simulate(_ p: PhoneProject, _ start: String, _ done: String) async {
        running[p.key] = "building"; say(start)
        let live = activity(p, rollback: false)
        live?.update(PhoneProject.stateWord("building"), stage: DeployStage.of("building"))
        try? await Task.sleep(for: .seconds(3))
        live?.finish(.live, L("Live (demo)", "Live (Demo)"))
        batchEnded(p.key, ok: true)
        if let i = projects.firstIndex(where: { $0.key == p.key }) {
            projects[i].liveSha = projects[i].headSha; projects[i].latestState = p.provider == .vercel ? "READY" : "live"
            projects[i].liveState = projects[i].latestState; projects[i].pendingCommits = 0; projects[i].pendingPRs = 0
            projects[i].pendingTitles = []
        }
        running[p.key] = nil
        say(done)
        writeSnapshot()
    }
}
