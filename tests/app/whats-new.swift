// "What's new": the CHANGELOG sections an update brought, and when the sheet comes.
import Foundation

func suite_whats_new() {
    let log = """
    # Changelog

    ## Unreleased

    - not yet out

    ## 0.10.0 - 2026-12-01

    ### Highlights

    - Ten
    - `code` and **bold**

    ## 0.9.1 - 2026-11-20
    - Nine one

    ## 0.9.0
    - Nine
    ## Older notes
    - not a version
    """
    let s = WhatsNew.sections(log)
    expect("whatsnew: released sections only", s.map(\.version), ["0.10.0", "0.9.1", "0.9.0"])
    expect("whatsnew: the date", s.first?.date ?? "nil", "2026-12-01")
    expect("whatsnew: no date", s.last?.date ?? "nil", "nil")
    expect("whatsnew: lines without blank edges", s.first?.lines ?? [], ["### Highlights", "", "- Ten", "- `code` and **bold**"])
    expect("whatsnew: a heading that is no version ends a section", s.last?.lines ?? [], ["- Nine"])
    expect("whatsnew: 0.10.0 is newer than 0.9.1", WhatsNew.newer("0.10.0", than: "0.9.1"), true)
    expect("whatsnew: the same is not newer", WhatsNew.newer("0.9.1", than: "0.9.1"), false)
    expect("whatsnew: not a version is never newer", WhatsNew.newer("dev", than: "0.9.1"), false)
    expect("whatsnew: after an update, newest first", WhatsNew.between(s, seen: "0.9.0", running: "0.10.0").map(\.version), ["0.10.0", "0.9.1"])
    expect("whatsnew: nothing above the running version", WhatsNew.between(s, seen: "0.9.0", running: "0.9.1").map(\.version), ["0.9.1"])
    expect("whatsnew: due after an update", WhatsNew.due(seen: "0.9.0", running: "0.10.0"), true)
    expect("whatsnew: not on a fresh install", WhatsNew.due(seen: nil, running: "0.10.0"), false)
    expect("whatsnew: not for the same version", WhatsNew.due(seen: "0.10.0", running: "0.10.0"), false)
    expect("whatsnew: not after a downgrade", WhatsNew.due(seen: "0.10.0", running: "0.9.1"), false)
    expect("whatsnew: Windows line ends", WhatsNew.sections("## 1.0.0 - 2026-01-01\r\n- one\r\n").first?.lines ?? [], ["- one"])
    let long = ["### Highlights", "", "- a", "- b", "", "- c", "### More", "- d"]
    expect("whatsnew: the highlights come first", WhatsNew.split(long).shown, ["### Highlights", "", "- a", "- b"])
    expect("whatsnew: the rest waits", WhatsNew.split(long).rest, ["- c", "### More", "- d"])
    expect("whatsnew: the All changes heading is the button", WhatsNew.split(["### Highlights", "- a", "### All changes", "", "- c"]).rest, ["- c"])
    expect("whatsnew: a short version is shown whole", WhatsNew.split(s.first?.lines ?? []).rest, [String]())
    expect("whatsnew: many lines without highlights are folded", WhatsNew.split((1...20).map { "- \($0)" }).shown.count, 12)
    // The CHANGELOG of this repository parses: the version in VERSION has its section.
    let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)  // tests/app-tests.sh runs from the root
    if let text = try? String(contentsOf: here.appendingPathComponent("CHANGELOG.md"), encoding: .utf8),
       let v = try? String(contentsOf: here.appendingPathComponent("VERSION"), encoding: .utf8) {
        let version = v.trimmingCharacters(in: .whitespacesAndNewlines)
        expect("whatsnew: the CHANGELOG has the section of VERSION", WhatsNew.sections(text).contains { $0.version == version }, true)
    }
}
