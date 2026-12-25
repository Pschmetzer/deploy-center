// Deploy Center for iPhone — The state of PhoneStore: the widget snapshot, the badge and the notes for what changed.

import Foundation
import LocalAuthentication
import Network
import UIKit
import UserNotifications
import WidgetKit

@MainActor
extension PhoneStore {
    // MARK: Widget snapshot, badge and notifications

    func makeSnapshot() -> DeploySnapshot {
        let incidents = demo ? [:] : Dictionary(IncidentStore.open().map { ($0.project, $0.startedAt) }, uniquingKeysWith: { a, b in min(a, b) })
        // The MDM's allowWidgetsDetails off: the lock screen shows counts and stand-ins, no names (IDEEN-74 F460).
        let details = ManagedConfig.current.widgetDetails(user: true)
        let rows: [DeploySnapshot.Project] = projects.compactMap { p in
            guard let s = p.snapshotStatus else { return nil }
            // Building or failed: since the attempt started, not since what is live. No commit text: no widget shows it.
            return .init(name: details ? p.shownName : NameMask.alias(p.key), platform: p.provider.rawValue, status: s, commits: p.pendingCommits ?? 0,
                         prs: p.pendingPRs ?? 0, since: s == .waiting ? p.oldestPendingAt : (p.latestAt ?? p.liveAt),
                         message: nil, key: p.key, incidentSince: incidents[p.key], hasDomain: p.domain != nil ? true : nil)
        }
        let order: [DeploySnapshot.Project.Status: Int] = [.building: 0, .failed: 1, .waiting: 2]
        let sorted = rows.sorted { (order[$0.status] ?? order.count, -$0.prs, $0.name) < (order[$1.status] ?? order.count, -$1.prs, $1.name) }
        // The saving is the Mac app's figure (handed over with the keys, a month's worth); without it the widget hides the line (IDEEN-12 C37).
        let saving: DeploySnapshot.Saving? = {
            guard !demo, !ignoreLink, ManagedConfig.current.costs(user: true) else { return nil }
            let m = max(0, linked?.savingPerMonth ?? 0)
            let total = feed?.savings.flatMap { $0.complete == true && ($0.usd ?? 0) >= 1 ? $0.usd : nil }
            guard m > 0 || total != nil else { return nil }
            return .init(before: m / 30, after: 0, total: total, since: feed?.savings?.since)
        }()
        let byPlatform = DeploySnapshot.platformCounts(rows) { name in
            let mine = projects.filter { $0.provider.rawValue == name }
            return (mine.waitingOnly.count, mine.waitingCommitCount, mine.waitingPRCount)
        }
        var snap = DeploySnapshot(at: loadedAt ?? Date(), demo: demo, waitingProjects: waiting.count,
                              waitingCommits: projects.waitingCommitCount, waitingPRs: waitingPRs,
                              building: rows.filter { $0.status == .building }.count,
                              failed: rows.filter { $0.status == .failed }.count, byPlatform: byPlatform, saving: saving, projects: sorted,
                              language: appLanguage, connected: demo || hasAccount,
                              catalog: Self.hideNames || !details ? nil : projects.map { .init(key: $0.key, name: $0.name, platform: $0.provider.rawValue, unknown: $0.unknown ? true : nil) },
                              upToDate: projects.filter(\.upToDate).count, liveAt: projects.compactMap(\.liveAt).max(), macState: macState, total: rows.count)
        snap.role = Roles.current().role.rawValue    // the widget shows a lock where this role does not deploy
        snap.keyRefused = keyRefused && !demo ? true : nil
        // With details off the lock screen widgets show numbers only; a managed phone is marked on the home screen.
        let managed = ManagedConfig.current.isManaged
        snap.widgetPolicy = managed || !details ? .init(hideNames: details ? nil : true, managed: managed ? true : nil) : nil
        snap.readsInBackground = !demo && Keychain.mayRead(inBackground: true)
        let unread = stale.filter { host in !projects.contains { $0.provider == host } }.map(\.rawValue).sorted()
        snap.unread = unread.isEmpty ? nil : unread
        snap.unknownOn = projects.filter(\.unknown).map(\.provider.rawValue) + unread
        snap.autopilot = demo || ignoreLink ? nil : autopilot?.autopilot    // the "Speed mode" control
        addFeed(to: &snap, named: details && !Self.hideNames)
        // Every row, so the filtered widget finds any project; only a very long list is cut.
        return snap.capped() ?? snap
    }

    /// What the widgets show from the Mac's feed (they cannot read it): freeze, today, on call, certificate, the week.
    /// <named>: false leaves names out (on call, certificate host).
    private func addFeed(to snap: inout DeploySnapshot, named: Bool) {
        let now = Date()
        var mac: Date?
        if !demo, !ignoreLink, let f = feed, f.fresh(now: now), let readAt = f.atDate {
            snap.frozen = f.closed(at: now)
            if snap.frozen == true { mac = f.freeze?.changesAt.flatMap { ISO8601DateFormatter().date(from: $0) } }
            if let t = f.today(at: now) {
                let sessions: DeploySnapshot.Today.Sessions? = f.claude.map { .init(running: $0.running, waiting: $0.waiting, done: $0.done, stopped: $0.stopped) }
                let deploys: DeploySnapshot.Today.Deploys? = f.deploys?.live.map { .init(live: $0, failed: t.failed) }
                snap.today = .init(day: Calendar.current.startOfDay(for: now), sessions: sessions, deploys: deploys)
            }
            if named, let name = f.oncall?.name, !name.isEmpty {
                let until = f.oncall?.until.flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
                snap.team = .init(at: readAt, onCall: name, onCallUntil: until)
            }
            let certificates = (f.domains?.list ?? []).filter { $0.kind == "tls" && $0.daysLeft != nil }
            if let next = certificates.min(by: { ($0.daysLeft ?? 0) < ($1.daysLeft ?? 0) }), let days = next.daysLeft {
                snap.tls = .init(days: days, host: named ? next.host : nil, at: readAt)
            }
            snap.week = f.deploys?.perDay.map { Array($0.suffix(7)) }
        }
        // The organization's own freeze holds also without the Mac.
        if let s = Freeze.active(Freeze.timeline(mdm: ManagedConfig.current.freezeCalendar ?? [], team: [], macUntil: mac, now: now).spans, now: now) {
            snap.frozen = true
            snap.freezeUntil = s.end
        }
    }

    /// How busy the paired Mac is, from the state it sent over the iPhone link; nil without the link or from an older Mac app.
    var macState: DeploySnapshot.MacState? {
        if demo { return .init(level: "yellow", waitingChecks: 2, at: loadedAt ?? Date()) }
        guard !ignoreLink, let s = autopilot else { return nil }
        return s.autopilot.mac?.sent(s.at)
    }

    /// Only the Mac's state is new and the list stays as it is: that part of the written snapshot changes, and only the
    /// "Mac" widget and the "Speed mode" control load again.
    func writeMacState() {
        let pilot = ignoreLink ? nil : autopilot?.autopilot
        guard !demo, let url = DeploySnapshot.groupURL, var snap = DeploySnapshot.read(url), !snap.demo,
              snap.macState != macState || snap.autopilot != pilot else { return }
        snap.macState = macState
        snap.autopilot = pilot
        Self.writeSnapshotFile(snap, to: url)
        WidgetCenter.shared.reloadTimelines(ofKind: DeploySnapshot.macStateKind)
        if #available(iOS 18, *) { ControlCenter.shared.reloadControls(ofKind: DeploySnapshot.speedStateControlKind) }
    }

    private static func writeSnapshotFile(_ snap: DeploySnapshot, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // After the first unlock (the widget reads it with the phone locked), and out of backups, like the last list.
        try? DeploySnapshot.encoder.encode(snap).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var res = url, v = URLResourceValues(); v.isExcludedFromBackup = true
        try? res.setResourceValues(v)
    }

    /// The widget is reloaded only when what it shows changed, or its time is 15 minutes old:
    /// each reload counts against the widget's daily budget.
    /// What the builds of the last 7 days cost, from a fresh feed; nil when unknown or the organization hides costs.
    var weekCost: Double? {
        guard ManagedConfig.current.costs(user: true), let f = demo ? DemoData.feed() : (ignoreLink ? nil : feed), f.fresh(), f.costs?.complete == true else { return nil }
        return CostLogic.clean(f.costs?.usd)
    }

    func writeSnapshot() {
        QuickActions.update(projects)
        Spotlight.index(projects, demo: demo)
        guard let url = DeploySnapshot.groupURL else { return }
        var snap = makeSnapshot()
        snap.weekUsd = weekCost
        let old = DeploySnapshot.read(url)
        Self.writeSnapshotFile(snap, to: url)
        // Widget reloads have a daily budget: only when the picture changed, or every 15 minutes so its
        // "as of" time stays true.
        let last = UserDefaults.standard.object(forKey: "widgetReloadAt") as? Date ?? .distantPast
        if !(old?.sameShown(as: snap) ?? false) || Date().timeIntervalSince(last) > 15 * 60 {
            UserDefaults.standard.set(Date(), forKey: "widgetReloadAt")
            WidgetCenter.shared.reloadAllTimelines()    // both widgets read the same snapshot
            ControlCenter.shared.reloadAllControls()
        }
    }

    /// The number on the app icon, when notifications are on: what Settings picks (waiting PRs unless said otherwise).
    func updateBadge() async {
        await refreshApprovalCount()    // the widget's number, after every load
        let d = UserDefaults.standard
        var n = 0
        if d.bool(forKey: "notify") && !demo {
            switch SettingsLogic.badge(failed: d.bool(forKey: "badgeFailed"), off: d.bool(forKey: SettingsLogic.badgeOffKey),
                                       approvals: d.bool(forKey: SettingsLogic.badgeApprovalsKey)) {
            case .waiting: n = waitingPRs
            case .failed: n = projects.filter(\.failed).count
            case .approvals: n = await approvalsOpen()    // asks GitHub, so only when picked
            case .none: break    // no number on the icon at all (IDEEN-74 ui 1134)
            }
        }
        try? await UNUserNotificationCenter.current().setBadgeCount(n)
    }

    /// "Your approval is needed": pull requests that ask this login or its team for a review, read at most every 30
    /// minutes. Keyed "feed", so each is told once; the name is left out while names are hidden.
    private func approvalEvents() async -> [(id: String, key: String, text: String)] {
        let d = UserDefaults.standard
        guard !demo, !offline, token(.github) != nil, RateGate.until == nil,
              Date().timeIntervalSince(d.object(forKey: "approvalNoteAt") as? Date ?? .distantPast) >= 30 * 60 else { return [] }
        d.set(Date(), forKey: "approvalNoteAt")
        return await readInbox(files: false).entries.map { e in
            let what = PhoneStore.hideNames ? "" : " (\(e.waiting.pull.repo) #\(e.waiting.pull.number))"
            return ("approval:" + e.id, "feed", L("Your approval is needed\(what).", "Deine Freigabe wird gebraucht\(what)."))
        }
    }

    /// After a background refresh: a note for what newly failed or newly waits. Only local notifications.
    func notifyChanges(from before: [PhoneProject]) async {
        guard UserDefaults.standard.bool(forKey: "notify") else { return }
        let old = Dictionary(before.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // A provider with no rows before (a new key, or a run that failed) has nothing to compare with:
        // all its projects would look new.
        let seen = Set(before.map(\.provider))
        var events: [(id: String, key: String, text: String)] = []
        // Good news too: a project that failed before and is fine now ("is live again").
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) {
            let o = old[p.key]
            if p.failed && !(o?.failed ?? false) { events.append(("failed:" + p.key, p.key, L("\(p.shownName) failed", "\(p.shownName) fehlgeschlagen"))) }
            else if (o?.failed ?? false) && !p.failed && !p.building && p.liveState != nil {
                events.append(("recovered:" + p.key, p.key, L("\(p.shownName) is live again", "\(p.shownName) ist wieder live")))
                IncidentStore.record(.fixed, project: p.key, text: L("Live again", "Wieder live"))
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
                        + WaitingDetail.text(commits: p.pendingCommits, prs: p.pendingPRs, since: p.oldestPendingAt)
                events.append(("waiting:" + p.key, p.key, text))
            }
        }
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) && QueueAlarm.stuck(state: p.latestState, since: p.latestAt) {
            events.append(("queued:" + p.key, p.key, L("\(p.shownName) has been queued for 30 minutes", "\(p.shownName) ist seit 30 Minuten in der Warteschlange")))
        }
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) && p.group == .waiting && StaleWaiting.stale(oldestPendingAt: p.oldestPendingAt) {
            events.append(("stale:" + p.key, p.key, L("\(p.shownName) has waited for over a day", "\(p.shownName) wartet seit über einem Tag")))
        }
        for p in projects where seen.contains(p.provider) && !stale.contains(p.provider) && FailureReminder.due(failed: p.failed, since: p.latestAt) {
            events.append(("reminder:" + p.key, p.key, L("\(p.shownName) is still failing", "\(p.shownName) schlägt weiter fehl")))
        }
        // An incident open for over a day: once a day, so it gets closed (with its summary) instead of forgotten.
        // Marked further down, only when it is really told.
        let incidents = IncidentStore.dueReminders()
        for i in incidents {
            let who = PhoneStore.hideNames ? "" : " (" + i.name + ")"
            events.append(("incident:" + i.id, i.project, L("An incident\(who) is open for over a day. End it?", "Ein Vorfall\(who) ist seit über einem Tag offen. Beenden?")))
        }
        // From the Mac's phone feed: a certificate or domain that runs out, the budget gone over. Not about one project.
        if let f = feed, !demo { for i in FeedNotes.items(f, hideNames: PhoneStore.hideNames, showCosts: ManagedConfig.current.costs(user: true),
                                                                   admin: [nil, .admin].contains(ManagedConfig.current.role)) { events.append((i.id, "feed", i.text)) } }
        events += await approvalEvents()
        let d = UserDefaults.standard
        let failuresOnly = d.bool(forKey: NoteChoice.failuresOnlyKey) || FocusNotes.failuresOnly()
        let muted = d.stringArray(forKey: NoteChoice.mutedKey) ?? [], hidden = Snooze.active(), quiet = QuietHours.active()
        let onCall = OnCallMode.active()
        func wanted(_ e: (id: String, key: String, text: String), quiet: Bool) -> Bool {
            let kind = e.id.split(separator: ":").first.map(String.init) ?? ""
            return OnCallMode.wanted(kind: kind, production: true, onCall: onCall,
                                     usual: NoteChoice.wanted(id: e.id, key: e.key, failuresOnly: failuresOnly, muted: muted, hidden: hidden[e.key] != nil, quiet: quiet))
        }
        // Held back by quiet hours or "Mute for today" only: no note now, but it stands in the history.
        for e in events where wanted(e, quiet: false) && (Notes.muted || !wanted(e, quiet: quiet)) && !(e.id.hasPrefix("failed:") && onCall) {
            await Notes.keep(e.text, project: e.key, id: e.id)
        }
        events.removeAll { !wanted($0, quiet: quiet) }
        // A Focus set to "Mute all": into the history, except a failure while on call.
        if FocusNotes.muteAll() {
            for e in events where !(onCall && e.id.hasPrefix("failed:")) { await Notes.keep(e.text, project: e.key == "feed" ? nil : e.key, id: e.id) }
            events.removeAll { !(onCall && $0.id.hasPrefix("failed:")) }
        }
        // Once per deploy, marked only when it is really told. Every note of the feed: its id names the day, month or step.
        events.removeAll { e in e.key == "feed" && (Notes.muted || !FeedNotes.take(e.id)) }
        events.removeAll { e in e.id.hasPrefix("reminder:") && (Notes.muted || !FailureReminder.take(projects.first { $0.key == e.key }?.latestId ?? e.key)) }
        events.removeAll { e in e.id.hasPrefix("stale:") && (Notes.muted || !StaleWaiting.take(e.key)) }
        events.removeAll { e in e.id.hasPrefix("queued:") && (Notes.muted || !QueueAlarm.take(projects.first { $0.key == e.key }?.latestId ?? e.key)) }
        events.removeAll { e in e.id.hasPrefix("incident:") && Notes.muted }
        for i in incidents where events.contains(where: { $0.id == "incident:" + i.id }) { IncidentStore.markReminded(i) }
        guard !events.isEmpty else { return }
        // News, after what was told before or is silenced is gone: the background fetch looks again sooner.
        d.set(Date(), forKey: RefreshPlan.changedKey)
        // A few: one note each, with a fixed id, so the same news replaces itself instead of piling up.
        // Many: one summary that says how many more there are.
        // Failures close together, or several with hidden names, are one note too; on call each failure stays its own.
        let failures = events.filter { $0.id.hasPrefix("failed:") }.count
        let burst = failures > 0 && !onCall ? FailureBurst.record(failures) : 0
        let combine = !onCall && (burst >= FailureBurst.threshold || (PhoneStore.hideNames && events.count > 1))
        if events.count <= 3 && !combine {
            let causeBy = Date().addingTimeInterval(5)    // for all of them together
            for e in events {
                let p = projects.first { $0.key == e.key }
                var cause: String?
                if let p, e.id.hasPrefix("failed:"), !Notes.muted { cause = await HTTP.$inBackground.withValue(true) { await noteCause(p, nil, until: causeBy) } }
                if let cause, e.id.hasPrefix("failed:") { CauseMemo.set(e.key, cause.components(separatedBy: "\n").last ?? cause) }
                var refusal: String?
                if let p, e.id.hasPrefix("failed:") || e.id.hasPrefix("reminder:"), !Notes.muted { refusal = await redeployRefusal(p, until: Date().addingTimeInterval(5)) }
                await Notes.post(e.text, project: e.key, projectName: p?.shownName, id: e.id, news: true, detail: cause,
                                 sha: p.flatMap { $0.foreignRepo ? nil : $0.headSha }, refusal: refusal,
                                 productionDomain: p?.domain?.isEmpty == false)
            }
        } else {
            let more = events.count - 3
            let head = burst >= FailureBurst.threshold ? L("\(burst) failures in 5 minutes: ", "\(burst) Fehler in 5 Minuten: ") : ""
            let tail = more > 0 ? " · " + L("+\(more) more", "+\(more) weitere") : ""
            // With hidden names the note says how many, never which.
            let count = max(burst, failures)
            let hidden = count > 1 ? L("\(count) projects failed. Open the app.", "\(count) Projekte fehlgeschlagen. App öffnen.") : nil
            await Notes.post(head + events.prefix(3).map(\.text).joined(separator: " · ") + tail,
                             project: nil, id: "summary", news: true, inbox: false, hiddenBody: hidden)
            // The history holds each one, also those behind "+N more". Muted ones are kept above.
            if !Notes.muted { for e in events { await Notes.keep(e.text, project: e.key == "feed" ? nil : e.key, id: e.id) } }
        }
    }
}
