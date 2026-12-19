// Chat formats, ticket links and the status export (ios/App/ChatFormat.swift, TicketLinks.swift, StatusExport.swift),
// IDEEN-74 P. Foundation only: ios/Tests/team-rules.sh runs these on Linux, ios/test.sh on a Mac.

import Foundation

func runChatFormatTests() {
    let m = "**Incident: shop <eu> & co** – SEV1\n- [Runbook](https://wiki.example.com/r?a=1&b=2)\n- [bad](javascript:alert(1))\nplain <b>"
    let slack = ChatFormat.slack.render(m).components(separatedBy: "\n")
    check(slack[0] == "*Incident: shop &lt;eu&gt; &amp; co* – SEV1", "chat: Slack bold and escaped")
    check(slack[1] == "• <https://wiki.example.com/r?a=1&b=2|Runbook>", "chat: Slack link and bullet")
    check(slack[2].hasPrefix("• bad (javascript:") && !slack[2].contains("<javascript"), "chat: a link that is not https stays text")
    check(slack[3] == "plain &lt;b&gt;", "chat: Slack escapes <, > and &")
    let teams = ChatFormat.teams.render(m).components(separatedBy: "\n")
    check(teams[0] == "**Incident: shop &lt;eu> &amp; co** – SEV1", "chat: Teams bold, < and & escaped")
    check(teams[1] == "- [Runbook](https://wiki.example.com/r?a=1&b=2)", "chat: Teams Markdown link")
    let plain = ChatFormat.plain.render(m).components(separatedBy: "\n")
    check(plain[0] == "Incident: shop <eu> & co – SEV1" && plain[1] == "- Runbook (https://wiki.example.com/r?a=1&b=2)", "chat: plain text without markup")
    check(ChatFormat.slack.render("[a|b](https://example.com/x)") == "<https://example.com/x|a/b>", "chat: | cannot end a Slack link early")
    check(!ChatFormat.safeURL("https://example.com/a>b") && !ChatFormat.safeURL("http://example.com") && ChatFormat.safeURL("https://example.com/a"), "chat: safe links")
    check(ChatFormat.markup(fromPlain: "Title\nline") == "**Title**\nline" && ChatFormat.markup(fromPlain: "") == "", "chat: the first line of a plain text is bold")
    check(ChatFormat.slack.render("**open") == "**open", "chat: an unclosed ** stays as it is")
}

func runTicketLinksTests() {
    let jira = TicketLinks.base("https://example.atlassian.net/browse/")
    let snow = TicketLinks.base("https://example.service-now.com/change_request.do?sysparm_query=number=")
    check(jira != nil && snow != nil, "tickets: https bases are taken")
    check(TicketLinks.base("http://example.com/") == nil && TicketLinks.base("https://user:pw@example.com/") == nil && TicketLinks.base("https://localhost/") == nil
          && TicketLinks.base("https://example.com/a b") == nil && TicketLinks.base(nil) == nil, "tickets: no http, user, bare host or spaces")
    let r = TicketLinks.find("OPS-123: fix login (#42), CHG0012345, UTF-8 and SHA-256, again OPS-123", repo: "acme/shop", ticketBase: jira, changeBase: snow)
    check(r.map(\.id) == ["OPS-123", "#42", "CHG0012345"], "tickets: Jira key, issue and change, each once, no UTF-8 or SHA-256")
    check(r[0].url?.absoluteString == "https://example.atlassian.net/browse/OPS-123", "tickets: the Jira link")
    check(r[1].url?.absoluteString == "https://github.com/acme/shop/issues/42", "tickets: the GitHub issue link")
    check(r[2].url?.absoluteString == "https://example.service-now.com/change_request.do?sysparm_query=number=CHG0012345", "tickets: the change link")
    let bare = TicketLinks.find("OPS-7 and #3", repo: nil, ticketBase: nil, changeBase: nil)
    check(bare.count == 2 && bare.allSatisfy { $0.url == nil }, "tickets: without bases or repo they are text")
    check(TicketLinks.find("a/OPS-1 x#2 #0 OPS-01 ops-5", repo: "a/b", ticketBase: jira, changeBase: nil).isEmpty, "tickets: no match inside paths, words, #0 or lower case")
    check(TicketLinks.find((1...9).map { "AB-\($0)" }.joined(separator: " "), repo: nil, ticketBase: nil, changeBase: nil).count == TicketLinks.limit, "tickets: at most five")
    check(TicketLinks.issueURL(repo: "not a repo", number: "1") == nil, "tickets: no issue link without owner/name")
    check(TicketLinks.repo(fromCommitURL: URL(string: "https://github.com/acme/shop/commit/abc")) == "acme/shop"
          && TicketLinks.repo(fromCommitURL: URL(string: "https://example.com/acme/shop")) == nil, "tickets: the repo of a commit address")
    check(TicketLinks.label(r[0]) == "Open ticket OPS-123", "tickets: the menu label")
}

func runStatusExportTests(fixtures: String) {
    let t0 = Date(timeIntervalSince1970: 1_766_000_000)
    let rows = [
        StatusExport.Row(name: "web", platform: "Vercel", state: "READY", failed: false, waitingCommits: 0, waitingPRs: 0, liveAt: t0, incidentSince: nil),
        StatusExport.Row(name: "api", platform: "Render", state: "build_failed", failed: true, waitingCommits: 2, waitingPRs: 1, liveAt: nil, incidentSince: t0),
        StatusExport.Row(name: "docs", platform: "Vercel", state: "READY", failed: false, waitingCommits: 3, waitingPRs: 0, liveAt: nil, incidentSince: nil),
    ]
    let d = StatusExport.make(rows, readAt: t0, demo: false, hideNames: false)
    check(d.projects.map(\.name) == ["api", "docs", "web"], "status export: failed, then waiting, then the rest")
    check(d.counts == .init(projects: 3, failed: 1, waiting: 2, openIncidents: 1), "status export: counts")
    let hidden = StatusExport.make(rows, readAt: t0, demo: false, hideNames: true)
    check(hidden.namesHidden && hidden.projects.map(\.name) == ["Project 1", "Project 2", "Project 3"] && !StatusExport.json(hidden).contains("\"api\""), "status export: hidden names leave no name")
    let text = StatusExport.json(d)
    check(text == StatusExport.json(StatusExport.make(rows, readAt: t0, demo: false, hideNames: false)), "status export: the same state gives the same text")
    check(text.contains("\"readAt\":\"2025-12-17T19:33:20Z\"") && text.contains("\"incidentSince\":\"2025-12-17T19:33:20Z\""), "status export: ISO times in UTC")
    // The keys match docs/status-export.schema.json: each required key is there, and no key the schema does not name.
    guard let sd = FileManager.default.contents(atPath: fixtures + "/../../../docs/status-export.schema.json"), let schema = try? JSONSerialization.jsonObject(with: sd) as? [String: Any],
          let props = schema["properties"] as? [String: Any], let required = schema["required"] as? [String],
          let item = (props["projects"] as? [String: Any])?["items"] as? [String: Any], let itemProps = item["properties"] as? [String: Any],
          let itemRequired = item["required"] as? [String], let countProps = (props["counts"] as? [String: Any])?["properties"] as? [String: Any],
          let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
        check(false, "status export: the schema and the JSON can be read"); return
    }
    check(Set(obj.keys) == Set(props.keys) && Set(required).isSubset(of: obj.keys), "status export: the top keys are the schema's")
    check(Set(((obj["counts"] as? [String: Any]) ?? [:]).keys) == Set(countProps.keys), "status export: the count keys are the schema's")
    let ps = obj["projects"] as? [[String: Any]] ?? []
    check(!ps.isEmpty && ps.allSatisfy { Set($0.keys).isSubset(of: itemProps.keys) && Set(itemRequired).isSubset(of: $0.keys) }, "status export: each project has the schema's keys and no other")
    check(Set(itemProps.keys) == Set(ps.flatMap(\.keys)), "status export: every key of the schema occurs in the sample")
    check((props["version"] as? [String: Any])?["const"] as? Int == StatusExport.version, "status export: the schema's version is the app's")
}
