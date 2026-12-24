// Deploy Center — "Why is this waiting?": one short line per row that says what stands between a
// merged change and production (a closed time, a rule, the queue, a missing key).

import Foundation

enum WaitReason {
    struct Context {
        /// The platform's key or login is missing: the app cannot deploy there.
        var keyMissing = false
        /// Observer mode: this Mac only watches.
        var observer = false
        /// Closed deploy times are on now; the reason may be empty.
        var freezeClosed = false
        var freezeReason: String? = nil
        /// "place 2 of 3" or "waits for X" (Store.queueText).
        var queue: String? = nil
        /// A rule that holds this project back, if one is set.
        var holdRule: String? = nil
        /// The project needs this many approvals from others (deploy-center.json), and who sets it ("from").
        var approvals: Int? = nil
        /// What GitHub has of them (`team ask`); nil while not known.
        var approvalRead: TeamAsk? = nil
        /// When the closed time ends today, "HH:MM".
        var opensAt: String? = nil
        /// Speed mode is on and deploys what a merged pull request brought (`speed status`).
        var speedDeploys = false
        /// The newest build of exactly this commit failed: `--skip-failed` leaves the project out.
        var commitFailed = false
    }

    /// The place that lifts the reason: a button next to the line.
    enum Fix: Equatable {
        case access, rules, window
        var title: String {
            switch self {
            case .access: return L("Open access settings", "Zugang öffnen")
            case .rules: return L("Show rules", "Regel ansehen")
            case .window: return L("Show window", "Fenster ansehen")
            }
        }
        var tab: SettingsTab {
            switch self {
            case .access: return .platforms
            case .rules, .window: return .deploy
            }
        }
    }

    /// Follows the order of `text`: the button belongs to the reason shown.
    static func fix(_ c: Context) -> Fix? {
        if c.keyMissing { return .access }
        if c.observer { return nil }
        if c.freezeClosed { return .window }
        if approvalText(c) != nil { return nil }
        return c.holdRule == nil ? nil : .rules
    }

    /// The most decisive reason first; nil when nothing known stands in the way (the row then
    /// simply waits for a click, which needs no line).
    static func text(_ c: Context) -> String? {
        if c.keyMissing { return L("Waiting: the key for this host is missing (\(SettingsTab.platforms.path))", "Wartet: der Schlüssel für diesen Host fehlt (\(SettingsTab.platforms.path))") }
        if c.observer { return L("Waiting: this Mac only watches (observer mode)", "Wartet: dieser Mac schaut nur zu (Beobachter-Modus)") }
        if c.freezeClosed {
            let why = (c.freezeReason ?? "").trimmingCharacters(in: .whitespaces)
            if let t = c.opensAt {
                return why.isEmpty ? L("Waiting: deploys are closed, opens at \(t)", "Wartet: Deploys sind gesperrt, öffnet um \(t)")
                                   : L("Waiting: deploys are closed (\(why)), opens at \(t)", "Wartet: Deploys sind gesperrt (\(why)), öffnet um \(t)")
            }
            return why.isEmpty ? L("Waiting: deploys are closed right now", "Wartet: Deploys sind gerade gesperrt")
                               : L("Waiting: deploys are closed (\(why))", "Wartet: Deploys sind gesperrt (\(why))")
        }
        if let approval = approvalText(c) { return approval }
        if let r = c.holdRule { return L("Waiting: the rule “\(r)” may hold it back", "Wartet: die Regel „\(r)“ hält es womöglich zurück") }
        if let q = c.queue { return L("Waiting: \(q)", "Wartet: \(q)") }
        if c.speedDeploys {
            return c.commitFailed
                ? L("Waiting: speed mode skips it, the build of this commit failed", "Wartet: der Speed-Modus überspringt es, der Build dieses Commits schlug fehl")
                : L("Waiting: speed mode deploys it after the next merged pull request", "Wartet: der Speed-Modus liefert es nach dem nächsten gemergten Pull Request aus")
        }
        return nil
    }

    /// Only what is still open: nothing once the commit is approved, and only the number asked for while unknown.
    private static func approvalText(_ c: Context) -> String? {
        guard let n = c.approvals, n > 0 else { return nil }
        guard let a = c.approvalRead else {
            return n == 1 ? L("Waiting: needs 1 approval", "Wartet: braucht 1 Freigabe") : L("Waiting: needs \(n) approvals", "Wartet: braucht \(n) Freigaben")
        }
        if a.ready { return nil }
        let m = a.missing
        if m == 0 { return L("Waiting: changes were requested on this commit", "Wartet: für diesen Commit wurden Änderungen verlangt") }
        return m == 1 ? L("Waiting for approval from 1 other person", "Wartet auf Freigabe von 1 weiteren Person")
                      : L("Waiting for approval from \(m) other people", "Wartet auf Freigabe von \(m) weiteren Personen")
    }

    /// The name of the first enabled "hold" rule that names this project, or that names none (every project).
    /// A rule names a project by its name; Render's id (srv-…) is not that, so the name counts too.
    static func holdRule(project: String, name: String? = nil, platform: Platform, in rules: RulesConfig) -> String? {
        let keys = ["\(platform.cli)/\(project)"] + (name.map { ["\(platform.cli)/\($0)"] } ?? [])
        return rules.rules.first { r in
            r.enabled && r.then == .hold && r.rawThen == nil && (r.projects.isEmpty || keys.contains { r.projects.contains($0) })
        }.map { $0.name.isEmpty ? L("unnamed", "ohne Namen") : $0.name }
    }
}
