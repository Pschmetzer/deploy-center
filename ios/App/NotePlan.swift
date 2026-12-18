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
    /// The name the stack summary uses ("3 more from <name>"); nil when the lock screen must not name projects.
    let summaryArgument: String?

    /// `id` is "kind:project" ("failed:site", "waiting:site", "recovered:...", "live:..."); `project` is the key of the project, if any.
    static func make(id: String?, project: String?, projectName: String? = nil, hideNames: Bool) -> NotePlan {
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
                        summaryArgument: name)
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
        return !failuresOnly || kind == "failed" || kind == "recovered" || kind == "reminder"
    }
}

/// "Hide until tomorrow": a project leaves the waiting list of this iPhone until the next day starts.
enum Snooze {
    static let defaultsKey = "snoozedProjects"
    static func active(now: Date = Date(), _ d: UserDefaults = .standard) -> [String: Date] {
        ((d.dictionary(forKey: defaultsKey) as? [String: Date]) ?? [:]).filter { $0.value > now }
    }
    static func hide(_ key: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        let cal = Calendar.current
        var all = active(now: now, d)
        all[key] = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
        d.set(all, forKey: defaultsKey)
    }
    static func clear(_ d: UserDefaults = .standard) { d.removeObject(forKey: defaultsKey) }
}

/// Projects pinned to the top of this iPhone's list (the Mac app has the same for its list). Keys only, kept on the device.
enum Pins {
    static let defaultsKey = "pinnedProjects"
    static func all(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: defaultsKey) ?? []) }
    /// Pins the project, or takes the pin off again.
    static func toggle(_ key: String, _ d: UserDefaults = .standard) {
        var keys = all(d)
        if keys.remove(key) == nil { keys.insert(key) }
        d.set(keys.sorted(), forKey: defaultsKey)
    }
}
