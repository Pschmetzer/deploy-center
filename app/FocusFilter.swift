// Deploy Center — A Focus filter (System Settings → Focus → a Focus → Focus filters → Deploy Center): while that
// Focus is on, only the notifications of the chosen projects come, or only failures. It only holds notifications
// back; nothing is deployed, stopped or changed. A broken live site and the rollback countdown always get through.

import AppIntents
import Foundation

/// What a Focus lets through. Stored in the defaults while the Focus is on, removed when it ends.
struct FocusRule: Codable, Equatable {
    /// Store.key of the chosen projects; empty: every project.
    var keys: [String] = []
    var failuresOnly = false
    /// Demo mode (project names hidden) while the Focus is on, for presentations.
    var maskNames: Bool? = nil
    /// When the Focus turned it on.
    var since: Date
    /// "Only until 17:00": the rule ends then, before the day is over.
    var until: Date? = nil

    static let defaultsKey = "focusRule"
    /// A Focus that ended while the app could not hear it must not silence the app for good: a rule ends on its own after a day.
    static let maxAge: TimeInterval = 24 * 3600

    /// Nothing chosen: the filter lets everything through, as without one.
    var isEmpty: Bool { keys.isEmpty && !failuresOnly && maskNames != true }

    /// Whether a notification may show. `key` nil: not about one project (free disk, savings), so only "only failures"
    /// holds it back. `urgent`: a broken live site or a rollback countdown, which always gets through.
    func allows(key: String?, failed: Bool, urgent: Bool = false) -> Bool {
        if urgent { return true }
        if failuresOnly && !failed { return false }
        if let key, !keys.isEmpty, !keys.contains(key) { return false }
        return true
    }

    /// The rule in force now: nil without one, when it is empty or older than a day.
    static func current(_ d: UserDefaults = .standard, now: Date = Date()) -> FocusRule? {
        guard let data = d.data(forKey: defaultsKey), let r = try? JSONDecoder().decode(FocusRule.self, from: data), !r.isEmpty else { return nil }
        // Ran out while the app did not hear the Focus end: the rule goes, and with it the demo mode it turned on.
        guard now.timeIntervalSince(r.since) < maxAge, r.until.map({ now < $0 }) ?? true else { store(nil, d); applyMask(false, d); return nil }
        return r
    }

    /// Stores the rule; an empty one (the Focus ended, or nothing chosen) removes it.
    static func store(_ r: FocusRule?, _ d: UserDefaults = .standard) {
        guard let r, !r.isEmpty, let data = try? JSONEncoder().encode(r) else { d.removeObject(forKey: defaultsKey); return }
        d.set(data, forKey: defaultsKey)
        scheduleExpiry(d)
    }

    /// Ends a rule with a deadline on time, also when nothing asks for it: `current` removes it and its demo mode.
    /// It reads the stored rule again then, so a rule set meanwhile is judged by its own deadline.
    static func scheduleExpiry(_ d: UserDefaults = .standard) {
        guard let data = d.data(forKey: defaultsKey), let until = (try? JSONDecoder().decode(FocusRule.self, from: data))?.until else { return }
        let wait = max(0, until.timeIntervalSinceNow) + 1
        nonisolated(unsafe) let defaults = d
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + wait) { _ = current(defaults) }
    }

    /// Turns demo mode on for the Focus and back off after it; a demo mode the person set themselves stays.
    static func applyMask(_ on: Bool, _ d: UserDefaults = .standard) {
        let ours = "focusSetDemo"
        if on, !d.bool(forKey: "demoMode") { d.set(true, forKey: "demoMode"); d.set(true, forKey: ours) }
        else if !on, d.bool(forKey: ours) { d.set(false, forKey: "demoMode"); d.removeObject(forKey: ours) }
    }

    /// One line for Settings and the filter's own label.
    var summary: String {
        let n = keys.count
        if keys.isEmpty && !failuresOnly && maskNames == true { return L("Project names hidden", "Projektnamen verborgen") }
        switch (failuresOnly, n) {
        case (false, 1): return L("Only 1 project", "Nur 1 Projekt")
        case (false, _): return L("Only \(n) projects", "Nur \(n) Projekte")
        case (true, 0): return L("Only failures", "Nur Fehler")
        case (true, 1): return L("Only failures of 1 project", "Nur Fehler von 1 Projekt")
        case (true, _): return L("Only failures of \(n) projects", "Nur Fehler von \(n) Projekten")
        }
    }
}

struct DeployFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Deploy Center notifications"
    static let description = IntentDescription("While this Focus is on, only the notifications of the chosen projects come, or only failures. A broken live site always gets through.")

    @Parameter(title: "Only these projects") var projects: [ProjectEntity]?
    @Parameter(title: "Only failures", default: false) var failuresOnly: Bool

    @Parameter(title: "Hide project names", default: false) var maskNames: Bool

    @Parameter(title: "Only until this hour (0 to 23)") var untilHour: Int?

    var rule: FocusRule {
        let now = Date()
        var r = FocusRule(keys: (projects ?? []).map(\.id), failuresOnly: failuresOnly, maskNames: maskNames, since: now)
        // The next time the clock shows that hour.
        if let h = untilHour, (0...23).contains(h) {
            r.until = Calendar.current.nextDate(after: now, matching: DateComponents(hour: h, minute: 0), matchingPolicy: .nextTime)
        }
        return r
    }

    var displayRepresentation: DisplayRepresentation {
        let r = rule
        return DisplayRepresentation(title: "\(r.isEmpty ? L("All notifications", "Alle Mitteilungen") : r.summary)")
    }

    /// Called when the Focus turns on (with the choice) and off (with nothing chosen, which removes the rule).
    func perform() async throws -> some IntentResult {
        FocusRule.store(rule)
        FocusRule.applyMask(maskNames)
        return .result()
    }
}
