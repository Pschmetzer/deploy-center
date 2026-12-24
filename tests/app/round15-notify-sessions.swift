// App tests, round 15: neutral notification text, the sessions memory, short names in demo mode.
// Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round15_notify_sessions() {
    let real = Notify.neutralText("Pull request waits: #4", "private-repo fix", failed: false, neutral: false)
    expect("neutral off keeps the text", real.title + "|" + real.body, "Pull request waits: #4|private-repo fix")
    let n = Notify.neutralText("Pull request waits: #4", "private-repo fix", failed: false, neutral: true)
    expect("neutral hides the title", n.title.contains("#4"), false)
    expect("neutral hides the body", n.body.contains("private-repo"), false)
    expect("neutral failure says a deploy needs a look", Notify.neutralText("x", "y", failed: true, neutral: true).title.isEmpty, false)

    func to(_ id: String, _ info: [AnyHashable: Any] = [:]) -> String { NotifyTarget.url(id: id, info: info)?.absoluteString ?? "main" }
    expect("click: a cloud session opens its pull request",
           to("sessions-acme/shop#claude/x:waiting", ["url": "https://github.com/acme/shop/pull/4"]), "https://github.com/acme/shop/pull/4")
    expect("click: local sessions open their window, a pull request note the pull request or the list",
           [to("sessions-acme/shop#claude/x:orphaned"), to("control-wait-abc"), to("desktop-session-waiting:abc"),
            to("prs-conflict:acme/shop#12:f00"), to("prs-merge:merged:acme/shop.example#3:f00"), to("prs-group"), to("daily-reminder")],
           ["deploycenter://sessions", "deploycenter://control?session=abc", "deploycenter://hub",
            "https://github.com/acme/shop/pull/12", "https://github.com/acme/shop.example/pull/3", "deploycenter://prs", "main"])
    expect("click: a pairing request opens the iPhone settings",
           SettingsNav.tab(from: URL(string: to("pair-abc"))!) == .iphone, true)
    // The session id out of every kind of control note; a note about no session marks none.
    let marked = ["control-asking-5f0c-11aa", "control-stuck-5f0c-11aa:no output for # min", "control-loop-5f0c-11aa:bash:npm test", "control-memory", "control-test"]
        .map { NotifyTarget.url(id: $0, info: [:]).flatMap { DeepLink.session($0) } ?? "-" }
    expect("click: the sessions window marks the session of the note", marked, ["5f0c-11aa", "5f0c-11aa", "5f0c-11aa", "-", "-"])
    let rows = [controlSession("shop"), controlSession("docs")]
    expect("click: the marked session shows although a filter leaves it out",
           [SessionControlText.withMarked("docs", [rows[0]], of: rows), SessionControlText.withMarked(nil, [rows[0]], of: rows)].map { $0.map(\.session).joined(separator: " ") },
           ["docs shop", "shop"])
    expect("click: the list and window links are read", ["control", "hub", "prs"].allSatisfy { DeepLink.panel(URL(string: "deploycenter://" + $0)!) != nil }, true)

    let seen: Set<String> = ["a#1:merged", "b#2:merged"], live: Set<String> = ["a#1:merged"]
    expect("seen: pruned when all repos were read", SessionsNews.kept(seen: seen, live: live, complete: true), live)
    expect("seen: kept when a repo failed", SessionsNews.kept(seen: seen, live: live, complete: false), seen)

    let first = SessionsNews.firstReads(repos: ["a", "b"], read: ["a", "gone"], failed: [])
    expect("first read: a new repo is unread, a removed one is dropped", [first.unread.sorted(), first.read.sorted()], [["b"], ["a", "b"]])
    expect("first read: a failed repo stays unread", SessionsNews.firstReads(repos: ["a", "b"], read: ["a"], failed: ["b"]).read, ["a"])
    expect("first read: undo after a removal reads silently again", SessionsNews.firstReads(repos: ["a", "b"], read: SessionsNews.firstReads(repos: ["a"], read: ["a", "b"], failed: []).read, failed: []).unread, ["b"])

    let d = UserDefaults.standard, before = d.object(forKey: "demoMode")
    d.set(true, forKey: "demoMode"); defer { if let before { d.set(before, forKey: "demoMode") } else { d.removeObject(forKey: "demoMode") } }
    var ui = Item(id: "ui", name: "ui", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil); ui.repo = nil
    expect("short name: whole word masked", Demo.scrub("ui failed", items: [ui]), "\(Demo.mask("ui")) failed")
    expect("short name: not cut out of other words", Demo.scrub("build quick", items: [ui]), "build quick")
}
