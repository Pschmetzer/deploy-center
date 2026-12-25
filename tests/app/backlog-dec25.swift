// App tests: preview comments, the Render key line, team chat, translocation. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_backlog_dec25() {
    // The organization's managed file in `deploys config --json`.
    let orgJSON = #"{"me":null,"readonly":{"value":false,"from":"default"},"sources":[],"managed":{"paths":["/x/managed.json"],"teamRepos":["acme/rules"],"observers":[],"readonly":false,"minApprovals":2,"error":null}}"#
    let org = try? JSONDecoder().decode(TeamConfig.self, from: Data(orgJSON.utf8))
    expect("managed: one line for the approvals, one for the repos", org?.organizationLines.count ?? -1, 2)
    let plain = try? JSONDecoder().decode(TeamConfig.self, from: Data(#"{"me":null,"readonly":{"value":false,"from":"default"},"sources":[],"managed":null}"#.utf8))
    expect("managed: nothing without a file", plain?.organizationLines.count ?? -1, 0)

    func keys(_ token: String, _ name: String, _ id: String?, at: Double) -> LinkedKeys {
        var k = LinkedKeys(vercel: token); k.from = name; k.macID = id; k.updated = Date(timeIntervalSince1970: at); return k
    }
    let a = keys("a", "Studio", "1", at: 100), b = keys("b", "Laptop", "2", at: 200)
    let both = PhoneLink.macs(own: [("1", a), ("2", b)], legacy: a)
    expect("two Macs: one each, newest first, the old item not twice", both.map(\.name), ["Laptop", "Studio"])
    expect("two Macs: the choice stays", PhoneLink.choose(both, selected: "1", legacy: b)?.id ?? "", "1")
    expect("two Macs: a gone choice falls back to the writer of the old item", PhoneLink.choose(both, selected: "9", legacy: a)?.id ?? "", "1")
    expect("a Mac with an older version is offered too", PhoneLink.macs(own: [("1", a)], legacy: keys("c", "Old", nil, at: 50)).map(\.id), ["1", ""])
    expect("off deletes the old item only when it is this Mac's",
           [PhoneLink.ownsLegacy(a, id: "1", own: a), PhoneLink.ownsLegacy(b, id: "1", own: a),
            PhoneLink.ownsLegacy(keys("a", "x", nil, at: 1), id: "1", own: a), PhoneLink.ownsLegacy(keys("z", "x", nil, at: 1), id: "1", own: a)],
           [true, false, true, false])
    expect("translocated: only the temporary folder", [Translocation.isTemporary("/private/var/folders/x/AppTranslocation/1/d/Deploy Center.app"),
                                                       Translocation.isTemporary("/Applications/Deploy Center.app")], [true, false])
    expect("paste key: a key with spaces around it", RenderKeyTest.pasted(" rnd_abcdefgh\n") ?? "", "rnd_abcdefgh")
    expect("paste key: other text is refused", RenderKeyTest.pasted("hello there") == nil && RenderKeyTest.pasted(nil) == nil, true)
    let reply = #"{"prs":[{"n":1,"branch":"a","open":2,"more":false,"text":"t"},{"n":2,"branch":"b","open":0},{"n":3,"branch":"","open":null}],"skipped":1}"#
    let c = try? JSONDecoder().decode(PreviewComments.self, from: Data(reply.utf8))
    expect("preview comments: only open ones are listed", c?.withOpen.map(\.n) ?? [], [1])
    expect("preview comments: unknown and skipped are said, not counted as none", c?.unread ?? -1, 2)
    expect("preview comments: asked by owner/repo", PreviewComments.args(name: "shop", vercel: true, repo: "github.com/acme/shop", prs: [4, 5]) ?? [],
           ["comments", "shop", "--repo", "acme/shop", "--prs", "4,5", "--json"])
    expect("preview comments: not for GitLab", PreviewComments.args(name: "shop", vercel: true, repo: "gitlab.example.com/acme/shop", prs: [4]) == nil, true)
    expect("preview comments: not without waiting pull requests", PreviewComments.args(name: "shop", vercel: true, repo: "acme/shop", prs: []) == nil, true)
}
