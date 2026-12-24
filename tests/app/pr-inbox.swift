// The review inbox (PRInbox.swift): who needs you and why, from gh's answer.
import Foundation

func suite_pr_inbox() {
    func pr(_ n: Int, author: String, extra: String = "") -> String {
        #"{"number":\#(n),"title":"T\#(n)","url":"https://github.com/acme/shop/pull/\#(n)","repository":{"nameWithOwner":"acme/shop"},"author":{"login":"\#(author)"}\#(extra)}"#
    }
    let talk = #","comments":{"nodes":[{"createdAt":"2026-02-02T00:00:00Z","author":{"__typename":"User","login":"eve"}},{"createdAt":"2026-02-03T00:00:00Z","author":{"__typename":"Bot","login":"ci"}},{"createdAt":"2026-02-03T00:00:00Z","author":{"__typename":"User","login":"me"}}]},"reviewThreads":{"nodes":[{"comments":{"nodes":[{"createdAt":"2026-01-01T00:00:00Z","author":{"__typename":"User","login":"eve"}}]}}]}"#
    let mine = [pr(2, author: "me", extra: #","mergeable":"CONFLICTING","reviewDecision":"CHANGES_REQUESTED""#),
                pr(3, author: "me", extra: talk), pr(4, author: "me"),
                pr(5, author: "eve", extra: #","mergeable":"CONFLICTING""#), pr(1, author: "eve")]
    let json = #"{"data":{"viewer":{"login":"me"},"asked":{"issueCount":1,"nodes":[\#(pr(1, author: "eve"))]},"involved":{"issueCount":51,"nodes":[\#(mine.joined(separator: ",")),{}]}}}"#
    let since = ISO8601DateFormatter().date(from: "2026-02-01T00:00:00Z")!
    let r = PRInboxReport.parse(Data(json.utf8), since: { _ in since })
    expect("pr-inbox: who needs you, asked first", r?.items.map(\.number) ?? [], [1, 2, 3])
    expect("pr-inbox: asked once", r?.items.first?.reasons ?? [], [PRInboxItem.Reason.review])
    expect("pr-inbox: your own", r?.items.dropFirst().first?.reasons ?? [], [PRInboxItem.Reason.changes, .conflicts])
    expect("pr-inbox: only others' new writing", r?.items.last?.reasons ?? [], [PRInboxItem.Reason.comments(1)])
    expect("pr-inbox: more than a page", r?.cut == true, true)
    expect("pr-inbox: not an answer", PRInboxReport.parse(Data("{}".utf8), since: { _ in since }) == nil, true)

    let rows = [PRsReport.Row(repo: "acme/shop", pr: 3, title: "T3", url: "https://github.com/acme/shop/pull/3", state: "conflict", why: nil, key: nil),
                PRsReport.Row(repo: "acme/shop", pr: 9, title: "T9", url: "https://github.com/acme/shop/pull/9", state: "changes", why: nil, key: nil),
                PRsReport.Row(repo: "acme/shop", pr: 8, title: "T8", url: "https://github.com/acme/shop/pull/8", state: "ready", why: nil, key: nil)]
    let all = PRInboxReport.merged(r?.items ?? [], rows)
    expect("pr-inbox: your own from deploys prs join", all.map(\.number), [1, 2, 3, 9])
    expect("pr-inbox: reasons unite", all.first { $0.number == 3 }?.reasons ?? [], [PRInboxItem.Reason.comments(1), .conflicts])

    let d = UserDefaults(suiteName: testSuite("pr-inbox-test"))!
    d.removePersistentDomain(forName: testSuite("pr-inbox-test"))
    let first = PRInboxSeen.since("a", defaults: d)
    expect("pr-inbox: before a look, the first opening", PRInboxSeen.since("b", defaults: d), first)
    PRInboxSeen.mark("a", at: since, defaults: d)
    expect("pr-inbox: after a look", PRInboxSeen.since("a", defaults: d), since)
    d.removePersistentDomain(forName: testSuite("pr-inbox-test"))
}
