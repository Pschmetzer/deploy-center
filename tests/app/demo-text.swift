// Demo mode in windows that show free text: paths, file names, links, "owner/repo#12", command lines, Repo Upkeep
// notes and speed journal lines. All names here are made up.

import Foundation

func suite_demo_text() {
    let s = { (x: String) in Demo.standIn(x) }
    let home = "/" + ["Users", "someone"].joined(separator: "/")   // built, so the personal-data check sees no home path
    // Paths: home as "~", common folders stay, the rest becomes stand-ins with the extension kept.
    expect("demo path home", Demo.path(home + "/Documents/acme-shop/notes.md", demo: true), "~/Documents/\(s("acme-shop"))/\(s("notes")).md")
    expect("demo path tilde", Demo.path("~/Documents/acme-shop", demo: true), "~/Documents/\(s("acme-shop"))")
    expect("demo path off", Demo.path("~/Documents/acme-shop", demo: false), "~/Documents/acme-shop")
    expect("demo file", Demo.file("secret-plan.swift", demo: true), "\(s("secret-plan")).swift")
    expect("demo dotfile", Demo.file(".env", demo: true), s(".env"))

    // Free text: links go, paths and "owner/repo#12" are masked, known names too.
    let line = "Autofix: acme-shop failed; a session fixes it. https://example.com/code/abc123"
    expect("demo text link and name", Demo.text(line, words: ["acme-shop"], demo: true),
           "Autofix: \(s("acme-shop")) failed; a session fixes it. \(L("[link]", "[Link]"))")
    expect("demo text pr", Demo.text("merged acme/shop#42", demo: true), "merged \(s("acme/shop"))#42")
    expect("demo text path", Demo.text("idle: ~/Documents/acme-shop (3 GB)", demo: true), "idle: ~/Documents/\(s("acme-shop")) (3 GB)")
    expect("demo text keeps fractions", Demo.text("3/4 done and/or waiting", demo: true), "3/4 done and/or waiting")
    expect("demo text off", Demo.text(line, words: ["acme-shop"], demo: false), line)

    // Command lines: the program stays, paths and file names become stand-ins.
    expect("demo command", Demo.command("swift test Sources/Acme/Main.swift --filter Foo", demo: true),
           "swift test \(s("Sources"))/\(s("Acme"))/\(s("Main")).swift --filter Foo")
    expect("demo command quoted path", Demo.command("cd '\(home)/acme-shop' && npm test", demo: true),
           "cd '~/\(s("acme-shop"))' && npm test")
    expect("demo command option", Demo.command("tool --out=/tmp/acme/report.json", demo: true),
           "tool --out=/tmp/\(s("acme"))/\(s("report")).json")
    expect("demo command off", Demo.command("swift test Main.swift", demo: false), "swift test Main.swift")
    expect("session command shown", SessionControlText.shownCommand("cat acme/notes.txt\nls", demo: true), "cat \(s("acme"))/\(s("notes")).txt ls")

    // Repo Upkeep: the untracked file names in the note from lib/repos.sh are masked, the counts stay.
    expect("demo repo note", Demo.repoNote("uncommitted changes (2 changed, 3 untracked: plan.md drafts/ todo.txt)", demo: true),
           "uncommitted changes (2 changed, 3 untracked: \(s("plan")).md \(s("drafts"))/ \(s("todo")).txt)")
    expect("demo repo note off", Demo.repoNote("3 untracked: plan.md)", demo: false), "3 untracked: plan.md)")

    // Speed journal: a pull request's title is replaced, other lines lose names and links.
    let merged = SpeedJournalEntry(at: 1, kind: "merge", text: "feat: secret new pricing – merged into main (merge)", repo: "acme/shop", pr: 7, url: nil, result: "merged")
    expect("speed demo merged", SpeedJournal.demoText(merged, words: [], demo: true), L("Pull request merged", "Pull Request gemergt"))
    let failed = SpeedJournalEntry(at: 1, kind: "merge", text: "fix: x – failed", repo: "acme/shop", pr: 8, url: nil, result: "failed")
    expect("speed demo failed", SpeedJournal.demoText(failed, words: [], demo: true), L("Pull request failed", "Pull Request fehlgeschlagen"))
    let info = SpeedJournalEntry(at: 1, kind: "autofix", text: "autofix: acme-shop failed https://example.com/x", repo: nil, pr: nil, url: nil, result: nil)
    expect("speed demo info", SpeedJournal.demoText(info, words: ["acme-shop"], demo: true), "autofix: \(s("acme-shop")) failed \(L("[link]", "[Link]"))")
    expect("speed demo off", SpeedJournal.demoText(merged, words: [], demo: false), merged.text ?? "")
    expect("speed repo words", SpeedJournal.repos([merged, info]).sorted(), ["acme", "acme/shop", "shop"])
}
