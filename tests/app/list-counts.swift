// App tests: repo groups, shared counts, tab counts and the error line. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_list_counts() {
    func row(_ n: String, _ repo: String?, ref: String? = nil, changed: Bool = true) -> Item {
        var i = Item(id: n, name: n, detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
        i.repo = repo; i.ref = ref; i.changed = changed; i.pendingCommits = changed ? 3 : 0
        return i
    }
    expect("repo key: case, host, suffix", RepoGroup.key("https://github.com/Me/Shop.git"), RepoGroup.key("me/shop"))
    expect("branch: full ref name", RepoGroup.branch("refs/heads/main"), RepoGroup.branch(nil))
    let split = [row("a", "me/x"), row("b", "me/y"), row("c", "ME/x")]
    expect("cluster joins spellings", RepoGroup.cluster(split).map(\.name), ["a", "c", "b"])
    expect("a repo split by a sort gets no header", RepoGroup.groups(split).map(\.showsHeader), [false, false, false])
    let same = [row("a", "me/x"), row("b", "me/x", ref: "main"), row("c", "me/x", ref: "staging")]
    expect("repeated: same repo and branch only", RepoGroup.repeated(same), [Store.key(same[1])])
    expect("repo header adds branches", ContentView.repoSummary(same),
           L("3 projects · 6 commits waiting", "3 Projekte · 6 Commits warten"))
    expect("tab count", ContentView.tabCountText(shown: 36, waiting: 5), L("36 · 5 waiting", "36 · 5 wartend"))
    expect("tab count, nothing waits", ContentView.tabCountText(shown: 36, waiting: 0), "36")
    expect("error line names the cause", Row.errorLine("Command \"npm run build\" exited with 1"),
           L("The build command failed", "Der Build-Befehl ist fehlgeschlagen"))
    expect("unknown error keeps its first line", Row.errorLine("something odd\nmore"), "something odd")
}
