// Deploy Center for iPhone — When and what a note or a Live Activity says. Pure logic (no UIKit, no
// UserNotifications), so ios/Tests can check it.

import Foundation

/// A time window (minutes of the day) in which only failed builds are reported. It may cross midnight.
enum QuietHours {
    static let onKey = "quietOn", fromKey = "quietFrom", toKey = "quietTo"
    static let defaultFrom = 22 * 60, defaultTo = 7 * 60
    static func contains(_ minute: Int, from: Int, to: Int) -> Bool {
        from == to ? false : from < to ? minute >= from && minute < to : minute >= from || minute < to
    }
    /// The same start and end: no quiet time at all (`contains` is never true).
    static func isEmpty(from: Int, to: Int) -> Bool { from == to }
    /// The quiet time runs past midnight (22:00 to 7:00).
    static func crossesMidnight(from: Int, to: Int) -> Bool { from > to }
    /// With `weekend` on, Saturday and Sunday are quiet all day (from 0:00 Saturday to 0:00 Monday); off by default.
    static let weekendKey = "quietWeekend"
    static func active(now: Date = Date(), _ d: UserDefaults = .standard, calendar: Calendar = .current) -> Bool {
        guard d.bool(forKey: onKey) else { return false }
        if d.bool(forKey: weekendKey), [1, 7].contains(calendar.component(.weekday, from: now)) { return true }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        return contains((c.hour ?? 0) * 60 + (c.minute ?? 0), from: d.object(forKey: fromKey) as? Int ?? defaultFrom,
                        to: d.object(forKey: toKey) as? Int ?? defaultTo)
    }
}

/// What the Focus filter asked for. A Focus that ended while the app could not hear it runs out after a day.
enum FocusNotes {
    static let key = "focusFailuresOnlySince", muteKey = "focusMuteAllSince"
    static let maxAge: TimeInterval = 24 * 3600
    static func store(failuresOnly: Bool, muteAll: Bool = false, now: Date = Date(), _ d: UserDefaults = .standard) {
        if failuresOnly { d.set(now, forKey: key) } else { d.removeObject(forKey: key) }
        if muteAll { d.set(now, forKey: muteKey) } else { d.removeObject(forKey: muteKey) }
    }
    /// "Mute all", for a Focus such as Sleep: nothing is told while it is on, the history keeps it.
    static func muteAll(now: Date = Date(), _ d: UserDefaults = .standard) -> Bool {
        (d.object(forKey: muteKey) as? Date).map { now.timeIntervalSince($0) < maxAge } ?? false
    }
    static func failuresOnly(now: Date = Date(), _ d: UserDefaults = .standard) -> Bool {
        (d.object(forKey: key) as? Date).map { now.timeIntervalSince($0) < maxAge } ?? false
    }
}

/// Failures that come close together: from the third within five minutes on they are told in one note.
enum FailureBurst {
    static let key = "noteFailureTimes", window: TimeInterval = 5 * 60, threshold = 3
    /// Notes <new> failures and answers how many there were within the window, these included.
    static func record(_ new: Int, now: Date = Date(), _ d: UserDefaults = .standard) -> Int {
        let recent = ((d.array(forKey: key) as? [Date]) ?? []).filter { now.timeIntervalSince($0) < window }
        let all = recent + Array(repeating: now, count: max(new, 0))
        d.set(Array(all.suffix(50)), forKey: key)
        return all.count
    }
}

/// Why a notification may not show, from the settings iOS reports. Pure: the caller reads UNNotificationSettings.
enum NoteDiagnosis {
    static func lines(allowed: Bool, banners: Bool, sound: Bool, lockScreen: Bool, summarized: Bool, timeSensitive: Bool) -> [String] {
        guard allowed else { return [L("Notifications are not allowed for Deploy Center.", "Mitteilungen sind für Deploy Center nicht erlaubt.")] }
        var out: [String] = []
        if !banners { out.append(L("Banners are off: a note only lands in the notification list.", "Banner sind aus: Eine Mitteilung landet nur in der Mitteilungsliste.")) }
        if !sound { out.append(L("Sound is off.", "Der Ton ist aus.")) }
        if !lockScreen { out.append(L("Nothing shows on the lock screen.", "Auf dem Sperrbildschirm erscheint nichts.")) }
        if summarized { out.append(L("Notes arrive in the scheduled summary, not at once.", "Mitteilungen kommen in der geplanten Zusammenfassung an, nicht sofort.")) }
        if !timeSensitive { out.append(L("Time-sensitive notes are off: a failed site waits behind a Focus, also while on call.", "Zeitkritische Mitteilungen sind aus: Ein Fehler einer Website wartet hinter einem Fokus, auch in der Bereitschaft.")) }
        return out.isEmpty ? [L("iOS shows notes from Deploy Center at once. A Focus can still hold them back.",
                                "iOS zeigt Mitteilungen von Deploy Center sofort. Ein Fokus kann sie trotzdem zurückhalten.")] : out
    }
}

/// Which note breaks through a Focus (`.timeSensitive`).
enum Urgency {
    /// Only a failure. On call every production failure does, as before (without the permission iOS shows it as usual).
    /// Otherwise the project needs a production domain (a site people see) and iOS must allow time-sensitive notes.
    static func timeSensitive(id: String?, productionDomain: Bool, onCall: Bool, allowed: Bool) -> Bool {
        guard (id ?? "").hasPrefix("failed:") else { return false }
        return onCall || (productionDomain && allowed)
    }
}

/// A build that has waited in the queue for too long: reported once per deploy.
enum QueueAlarm {
    static let after: TimeInterval = 30 * 60
    static let notedKey = "queueNoted"
    static func stuck(state: String?, since: Date?, now: Date = Date()) -> Bool {
        guard let since, ["queued", "initializing", "created"].contains(state?.lowercased() ?? "") else { return false }
        return now.timeIntervalSince(since) >= after
    }
    /// True the first time for this deploy.
    static func take(_ id: String, _ d: UserDefaults = .standard) -> Bool {
        var seen = d.stringArray(forKey: notedKey) ?? []
        if seen.contains(id) { return false }
        seen.append(id)
        d.set(Array(seen.suffix(50)), forKey: notedKey)
        return true
    }
}

/// One note at a fixed time with the counts, instead of one note for everything.
enum MorningSummary {
    static let onKey = "summaryOn", timeKey = "summaryTime", id = "morning-summary"
    static let defaultTime = 8 * 60
    /// Nil when there is nothing to tell. Counts only: no project names. `closed`: deploys are closed at the note's
    /// time (PhoneFeed.closed(at:)); said only when something waits, since then it is why it still waits.
    static func text(waiting: Int, failed: Int, asOf: String, closed: Bool? = nil) -> String? {
        var parts: [String] = []
        // "Waiting: 1" reads right for every number.
        if waiting > 0 { parts.append(L("Waiting: \(waiting)", "Wartend: \(waiting)")) }
        if waiting > 0, closed == true { parts.append(L("deploys closed", "Deploys gesperrt")) }
        if failed > 0 { parts.append(L("Failed: \(failed)", "Fehlgeschlagen: \(failed)")) }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: ", ") + " " + L("(as of \(asOf))", "(Stand \(asOf))")
    }
    /// The next time the clock shows `minute` (of the day), after `now`.
    static func next(after now: Date, minute: Int, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: minute / 60, minute: minute % 60), matchingPolicy: .nextTime)
    }
}

/// How soon iOS is asked for the next background check. Nil: as soon as it allows (a build runs).
enum RefreshPlan {
    static let changedKey = "lastChangeAt"
    static func delay(hour: Int, building: Bool, sinceChange: TimeInterval?) -> TimeInterval? {
        if building { return nil }
        if hour >= 22 || hour < 6 { return 60 * 60 }
        return (sinceChange ?? 0) > 4 * 3600 ? 30 * 60 : 15 * 60
    }
}

/// The second line of a failure note: the first error line of the masked log and the likely cause.
enum NoteCause {
    static let maxLine = 140
    /// `lines` must already be masked (LogMask).
    static func line(lines: [String], errorAt: Int?, german: Bool) -> String? {
        var parts: [String] = []
        if let i = errorAt, lines.indices.contains(i) {
            let l = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if !l.isEmpty { parts.append(l.count > maxLine ? String(l.prefix(maxLine - 1)) + "…" : l) }
        }
        if let h = FailureHint.hint(lines: lines, errorAt: errorAt) { parts.append(h.text(german: german)) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

/// Words of a Live Activity.
/// Which Live Activities of running builds are over although nobody ended them: the app was suspended or killed
/// meanwhile (no push), so "queued" would stay on the lock screen for hours.
enum ActivitySweep {
    /// No update for this long and nobody follows the build: the state is not known any more.
    static let silent: TimeInterval = 5 * 60

    /// `key`: the project of the activity (nil: "Deploy all"). `following`: projects this app polls right now.
    /// `building`: projects whose provider still reports a build. Ends it when nobody follows it and either
    /// the provider knows no build any more (it finished, or a newer deploy is live) or nothing came for `silent`.
    static func shouldEnd(key: String?, updated: Date, following: Set<String>, building: Set<String>, now: Date = Date()) -> Bool {
        if let key, following.contains(key) { return false }
        let quiet = now.timeIntervalSince(updated) >= silent
        guard let key else { return quiet }
        return !building.contains(key) || quiet
    }
}

/// Where a running deploy is, for the ring in the Dynamic Island: queue, build, going live.
enum DeployStep: Int {
    case queued = 1, building, goingLive
    static let count = 3
    /// From the host's raw state (as `PhoneProject.stateWord` reads it); nil when it names none of the three.
    init?(state: String) {
        switch state.lowercased() {
        case "queued", "created", "initializing": self = .queued
        case "building", "build_in_progress": self = .building
        case "update_in_progress", "pre_deploy_in_progress", "deploying": self = .goingLive
        default: return nil
        }
    }
}

/// The Live Activity of a failed production deploy stays until the project is green again.
enum IncidentActivity {
    enum Next: Equatable { case keep, resolved, gone }
    /// `hostRead`: its host answered the last load. `listed`: the project is still in the list. A failure, a running
    /// retry or a canceled one keeps it, and so does a host that did not answer.
    static func next(hostRead: Bool, listed: Bool, failed: Bool, building: Bool, canceled: Bool) -> Next {
        guard hostRead else { return .keep }
        guard listed else { return .gone }
        return failed || building || canceled ? .keep : .resolved
    }
}

enum ActivityWords {
    /// " · usually 40 s": the median build time of this project; empty when it is not known.
    static func usual(_ typical: TimeInterval?) -> String {
        guard let t = typical, t >= 5 else { return "" }
        let v = t < 90 ? "\(Int((t / 5).rounded()) * 5) s" : "\(Int((t / 60).rounded())) min"
        return " · " + L("usually \(v)", "meist \(v)")
    }
    static func rolledBack(to sha: String?) -> String {
        guard let s = sha, !s.isEmpty else { return L("Rolled back", "Zurückgerollt") }
        let short = String(s.prefix(7))
        return L("Rolled back to \(short)", "Zurückgerollt auf \(short)")
    }
    /// "Deploy all" in one activity: "3 of 5 live", and how many failed when any did. No names.
    static func batch(live: Int, failed: Int, total: Int) -> String {
        L("\(live) of \(total) live", "\(live) von \(total) live") + (failed > 0 ? L(", \(failed) failed", ", \(failed) fehlgeschlagen") : "")
    }
}

/// What is behind a "waiting" note: " (3 commits, 2 PRs, since 2 days)"; empty when nothing is known. No names.
enum WaitingDetail {
    static func text(commits: Int?, prs: Int?, since: Date?, now: Date = Date()) -> String {
        var parts: [String] = []
        if let c = commits, c > 0 { parts.append(plural(c, ("commit", "Commit"), ("commits", "Commits"))) }
        if let n = prs, n > 0 { parts.append(plural(n, ("PR", "PR"), ("PRs", "PRs"))) }
        if let s = since, now.timeIntervalSince(s) >= 86_400 {
            let days = Int(now.timeIntervalSince(s) / 86_400)
            parts.append(L("for \(plural(days, ("day", "Tag"), ("days", "Tagen")))", "seit \(plural(days, ("day", "Tag"), ("days", "Tagen")))"))
        }
        return parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
    }
}
