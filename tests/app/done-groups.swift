// App tests: finished Claude sessions grouped by project (DesktopSessionsText.byProject).

import Foundation

@MainActor func suite_done_groups() {
    expect("project: a plain folder", DesktopSessionsText.project("/Users/you/Code/shop"), "shop")
    expect("project: a worktree belongs to its folder", DesktopSessionsText.project("/Users/you/Code/shop/.claude/worktrees/calm-owl-1"), "shop")
    expect("project: no folder", DesktopSessionsText.project(""), "?")
    func s(_ id: String, _ folder: String) -> DesktopSessionsSnapshot.Session? {
        try? JSONDecoder().decode(DesktopSessionsSnapshot.Session.self,
            from: Data(#"{"id":"\#(id)","title":"t","folder":"\#(folder)","state":"done","prs":[],"openUrl":""}"#.utf8))
    }
    let all = [s("1", "/a/web"), s("2", "/a/api"), s("3", "/a/web/.claude/worktrees/w"), s("4", "/a/api")].compactMap { $0 }
    let g = DesktopSessionsText.byProject(all)
    expect("groups: two projects, equal size by name", g.map(\.project), ["api", "web"])
    expect("groups: sessions keep their order", g[1].sessions.map(\.id), ["1", "3"])
}
