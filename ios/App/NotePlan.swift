// Deploy Center for iPhone — How a local notification is grouped and ranked. Pure logic (no UserNotifications),
// so ios/Tests can check it; Notes.post turns the plan into a notification.

import Foundation

struct NotePlan: Equatable {
    enum Level: Equatable { case active, passive }

    /// Notifications with the same thread are stacked together: one thread per project, one for the summary.
    let thread: String
    /// 0...1: what rises in the notification summary and what falls.
    let relevance: Double
    let level: Level
    /// A waiting note offers "Deploy with Face ID"; every other note offers Open and Mute.
    let waiting: Bool
    /// A failure note offers "Deploy again"; not when a rule would refuse that deploy right now.
    let redeploy: Bool
    /// The name the stack summary uses ("3 more from <name>"); nil when the lock screen must not name projects.
    let summaryArgument: String?

    /// `id` is "kind:project" ("failed:site", "waiting:site", "recovered:...", "live:..."); `project` is the key of the project, if any.
    static func make(id: String?, project: String?, projectName: String? = nil, hideNames: Bool, refused: Bool = false) -> NotePlan {
        let kind = (id ?? "").split(separator: ":").first.map(String.init) ?? ""
        let relevance: Double
        switch kind {
        case "failed": relevance = 1.0
        case "waiting": relevance = 0.3
        case "recovered", "live": relevance = 0.5
        default: relevance = 0.7
        }
        let name = hideNames ? nil : projectName.flatMap { $0.isEmpty ? nil : $0 }
        return NotePlan(thread: project.map { "deploy-center-" + $0 } ?? "deploy-center",
                        relevance: relevance,
                        level: kind == "failed" || kind == "reminder" ? .active : .passive,
                        waiting: (id ?? "").hasPrefix("waiting:"),
                        redeploy: !refused,
                        summaryArgument: name)
    }

    /// The note whose urgency a summary of <ids> takes: a failure (one with a production domain first), else a
    /// failure that stands, else none. A summary of failures is as loud as one of them.
    static func urgent(of ids: [String], domains: Set<String>) -> String? {
        let failed = ids.filter { $0.hasPrefix("failed:") }
        return failed.first { domains.contains(String($0.dropFirst("failed:".count))) } ?? failed.first ?? ids.first { $0.hasPrefix("reminder:") }
    }

    /// The identifier of a request: the same news replaces itself instead of piling up.
    static func identifier(id: String?, project: String?) -> String { id ?? "deploy-\(project ?? "")" }
}

/// What the person wants to be told about, on this iPhone.
enum NoteChoice {
    static let failuresOnlyKey = "notifyFailuresOnly", mutedKey = "notifyMutedProjects"
    /// `id` as in `NotePlan.make`. "Failures only" keeps failures and their recovery.
    static func wanted(id: String, key: String, failuresOnly: Bool, muted: [String], hidden: Bool = false, quiet: Bool = false) -> Bool {
        if muted.contains(key) { return false }
        let kind = id.split(separator: ":").first.map(String.init) ?? ""
        if hidden && (kind == "waiting" || kind == "stale") { return false }
        if quiet { return kind == "failed" }    // quiet hours: only red builds
        return !failuresOnly || kind == "failed" || kind == "recovered" || kind == "reminder" || kind == "incident"
    }
}

/// "Hide until tomorrow morning": a project leaves the waiting list of this iPhone until 7:00 the next day.
enum Snooze {
    static let defaultsKey = "snoozedProjects"
    static func active(now: Date = Date(), _ d: UserDefaults = .standard) -> [String: Date] {
        ((d.dictionary(forKey: defaultsKey) as? [String: Date]) ?? [:]).filter { $0.value > now }
    }
    /// The choice sheet's "hide until tomorrow": the same as the list's `SnoozeLength.tomorrow`.
    static func hide(_ key: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        hide(key, for: .tomorrow, now: now, d)
    }
    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: defaultsKey) }
}

/// Projects pinned to the top of this iPhone's list (the Mac app has the same for its list). Keys only, kept on the device.
enum Pins {
    static let defaultsKey = "pinnedProjects"
    static func all(_ d: UserDefaults = .standard) -> Set<String> { Set(ordered(d)) }
    /// The pins in the person's own order (a new pin goes last).
    static func ordered(_ d: UserDefaults = .standard) -> [String] {
        var seen = Set<String>()
        return (d.stringArray(forKey: defaultsKey) ?? []).filter { seen.insert($0).inserted }
    }
    /// Pins the project, or takes the pin off again.
    static func toggle(_ key: String, _ d: UserDefaults = .standard) {
        var keys = ordered(d)
        if let i = keys.firstIndex(of: key) { keys.remove(at: i) } else { keys.append(key) }
        d.set(keys, forKey: defaultsKey)
    }
    /// Moves pins as a list's onMove does: `offsets` are the old places, `destination` the place before the move.
    static func move(from offsets: IndexSet, to destination: Int, _ d: UserDefaults = .standard) {
        let keys = ordered(d)
        let moving = offsets.filter { $0 < keys.count }.map { keys[$0] }
        var rest = keys.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        let before = offsets.filter { $0 < min(destination, keys.count) }.count
        rest.insert(contentsOf: moving, at: max(0, min(destination - before, rest.count)))
        d.set(rest, forKey: defaultsKey)
    }
    /// Takes the pins off projects that are gone; called after a complete load.
    static func prune(keeping keys: Set<String>, _ d: UserDefaults = .standard) {
        d.set(ordered(d).filter { keys.contains($0) }, forKey: defaultsKey)
    }
}
