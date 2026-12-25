// App tests: preview comments, the Render key line, team chat, translocation. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_backlog_dec25() {
    expect("paste key: a key with spaces around it", RenderKeyTest.pasted(" rnd_abcdefgh\n") ?? "", "rnd_abcdefgh")
    expect("paste key: other text is refused", RenderKeyTest.pasted("hello there") == nil && RenderKeyTest.pasted(nil) == nil, true)
    let reply =#"{"prs":[{"n":1,"branch":"a","open":2,"more":false,"text":"t"},{"n":2,"branch":"b","open":0},{"n":3,"branch":"","open":null}],"skipped":1}"#
    let c = try? JSONDecoder().decode(PreviewComments.self, from: Data(reply.utf8))
    expect("preview comments: only open ones are listed", c?.withOpen.map(\.n) ?? [], [1])
    expect("preview comments: unknown and skipped are said, not counted as none", c?.unread ?? -1, 2)
    expect("preview comments: asked by owner/repo", PreviewComments.args(name: "shop", vercel: true, repo: "github.com/acme/shop", prs: [4, 5]) ?? [],
           ["comments", "shop", "--repo", "acme/shop", "--prs", "4,5", "--json"])
    expect("preview comments: not for GitLab", PreviewComments.args(name: "shop", vercel: true, repo: "gitlab.example.com/acme/shop", prs: [4]) == nil, true)
    expect("preview comments: not without waiting pull requests", PreviewComments.args(name: "shop", vercel: true, repo: "acme/shop", prs: []) == nil, true)
}
