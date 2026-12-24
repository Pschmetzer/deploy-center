// Deploy Center — when "Everything merged is live" may be said, and what is said instead.

import Foundation

extension Lax {
    /// The script's UNKNOWN_RULE: why it could not tell where the branch stands ("" when it gave no reason); nil when it
    /// could, or when there is nothing to compare (no repo) or nothing to build (paused).
    func unknownWhy(repo: String?, head: Bool) -> String? {
        guard str("noRepo") == nil, bool("paused") != true else { return nil }
        return str("fetchError") ?? str("headError") ?? (repo != nil && !head ? "" : nil)
    }
}

extension Item {
    /// Whether anything waits is not known for this row: it never counts as live.
    var headUnknown: Bool { unknownWhy != nil && deployable }

    /// What to do about it, from the script's reason.
    nonisolated static func unknownStep(_ why: String) -> String {
        let t = why.lowercased()
        if t.contains("glab") { return L("Run glab auth login in a terminal.", "Im Terminal glab auth login ausführen.") }
        if t.isEmpty || t.contains("auth login") || t.contains("not installed") || t.contains("401") {
            return L("Run gh auth login in a terminal.", "Im Terminal gh auth login ausführen.")
        }
        if t.contains("403") || t.contains("cannot see") {
            return L("Check the branch name and that this login may see the repo (SSO).", "Branch-Namen prüfen und ob diese Anmeldung das Repo sehen darf (SSO).")
        }
        return L("Reload in a few minutes.", "In ein paar Minuten neu laden.")
    }

    /// State, reason and next step in one, for the row's help, VoiceOver, the details and Siri.
    var unknownText: String {
        let why = unknownWhy ?? ""
        return L("State unknown", "Stand unbekannt") + (why.isEmpty ? "" : ": " + LogTools.maskSecrets(why)) + ". " + Item.unknownStep(why)
    }
}

enum LiveDoubt {
    /// What to say instead of "everything is live"; nil when it may be said. Pure.
    static func text(unknown: [String]) -> String? {
        guard !unknown.isEmpty else { return nil }
        let names = unknown.prefix(3).joined(separator: ", ")
            + (unknown.count > 3 ? L(" and \(unknown.count - 3) more", " und \(unknown.count - 3) weitere") : "")
        return L("State unknown: \(names)", "Stand unbekannt: \(names)")
    }
}

extension Store {
    /// `LiveDoubt` for these platforms' lists; hidden projects stay out, as in the counts.
    func liveDoubt(_ platforms: [Platform] = Platform.allCases) -> String? {
        LiveDoubt.text(unknown: platforms.flatMap { items[$0] ?? [] }.filter { !isHidden($0) && $0.headUnknown }.map { Demo.mask($0.name) })
    }
}
