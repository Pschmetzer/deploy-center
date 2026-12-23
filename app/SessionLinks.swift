// Deploy Center — ties Claude sessions to projects: a session whose folder is named like the repo is shown in the
// project's details, and a merged cloud session says whether its pull request is live. Display only.

import SwiftUI

enum SessionLinks {
    static func short(_ repo: String?) -> String? { repo?.split(separator: "/").last.map { $0.lowercased() } }

    /// The sessions on this Mac that sit in the project's repo folder (or one named like the project), still running.
    static func here(_ sessions: [ControlSession], repo: String?, name: String) -> [ControlSession] {
        let names = Set([short(repo), name.lowercased()].compactMap { $0 })
        // By the path, so a worktree (`…/shop/.claude/worktrees/x`) counts for its project.
        return sessions.filter { $0.live && names.contains(DesktopSessionsText.project($0.cwd).lowercased()) }
    }

    /// For a merged pull request: true live, false still waiting in one of the repo's projects, nil without such a project.
    static func isLive(pr: Int?, repo: String, items: [Item]) -> Bool? {
        let mine = items.filter { $0.repo?.lowercased() == repo.lowercased() }
        guard let pr, !mine.isEmpty else { return nil }
        if mine.contains(where: { i in i.pendingList?.contains { $0.n == pr } == true }) { return false }
        // A list the script cut short cannot say "live".
        return mine.allSatisfy { ($0.pendingPRs ?? 0) == ($0.pendingList?.count ?? 0) } ? true : nil
    }
}

/// In the project's details: "a Claude session works here", with the way to the sessions window.
struct ProjectSessionHint: View {
    let item: Item
    @ObservedObject var control = SessionControlStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let n = SessionLinks.here(control.sessions, repo: item.repo, name: item.name).count
        if n > 0 {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").accessibilityHidden(true)
                Text(n == 1 ? L("A Claude session is working in this repo", "Eine Claude-Sitzung arbeitet an diesem Repo")
                            : L("\(n) Claude sessions are working in this repo", "\(n) Claude-Sitzungen arbeiten an diesem Repo"))
                Button(L("Show", "Zeigen")) { openWindow(id: "control") }.buttonStyle(.link)
            }
            .font(.caption).padding(.horizontal, 16).padding(.bottom, 6)
        }
    }
}
