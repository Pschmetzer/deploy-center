// Deploy Center — a build that fails while its host or git reports a problem says so, and is named again once
// that is over. Nothing is restarted by itself.

import Foundation

extension Store {
    /// Who reports a problem that a build of this row depends on: its host, else its git host. Pure.
    nonisolated static func outage(in issues: [String], platform: Platform, repo: String?) -> String? {
        let git = repo?.lowercased().hasPrefix("gitlab.com/") == true ? "GitLab" : "GitHub"
        return [platform.rawValue, git].first { who in issues.contains { $0.hasPrefix(who + ":") } }
    }

    /// The failed state as the row, the journal and the notification get it. `listed`: false when nobody knows
    /// whether it failed.
    func noteOutage(_ p: Platform, _ id: String, _ state: RunState, listed: Bool) -> RunState {
        let row = items[p]?.first { $0.id == id }, key = "\(p.cli)/\(id)"
        // Gone out since: nothing to start again.
        if case .done = state { for who in failedInOutage.keys { failedInOutage[who]?[key] = nil } }
        guard case .failed(let why) = state, let who = Self.outage(in: providerIssues, platform: p, repo: row?.repo) else { return state }
        if listed, let name = row?.name ?? rowNames[key] { failedInOutage[who, default: [:]][key] = name }
        return .failed(why + " – " + L("\(who) is reporting a problem right now", "\(who) meldet gerade eine Störung"))
    }

    /// `fine`: status pages that were just read and report nothing. A page that cannot be read ends no outage.
    func announceOutageOver(_ fine: [String]) {
        for who in fine {
            guard let failed = failedInOutage.removeValue(forKey: who)?.values.sorted(), let first = failed.first else { continue }
            let names = failed.joined(separator: ", ")
            say(L("\(who) reports no problem any more", "\(who) meldet keine Störung mehr"),
                L("Failed meanwhile: \(names). Start them again from their rows.", "Währenddessen gescheitert: \(names). Neu starten in ihrer Zeile."),
                ok: true, project: first)
        }
    }
}
