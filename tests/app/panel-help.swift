// The "?" per panel (app/PanelHelp.swift): two lines each, and a docs page that exists.
import Foundation

func suite_panel_help() {
    let pages = (try? String(contentsOfFile: "scripts/build-docs.py", encoding: .utf8)) ?? ""
    for t in HelpTopic.allCases {
        expect("help \(t.rawValue): two lines", t.lines.components(separatedBy: "\n").count, 2)
        expect("help \(t.rawValue): its page is a docs page", pages.contains("(\"\(t.page.slug)\", "), true)
        let name = pages.components(separatedBy: "(\"\(t.page.slug)\", ").dropFirst().first?
            .components(separatedBy: "\"docs/").dropFirst().first?.components(separatedBy: ".md\"").first ?? ""
        expect("help \(t.rawValue): a German page only where one exists",
               FileManager.default.fileExists(atPath: "docs/\(name).de.md"), t.page.german)
    }
    expect("help: English link", HelpTopic.repos.url(german: false).absoluteString, "https://deploycenter.app/docs/repos/")
    expect("help: German link", HelpTopic.repos.url(german: true).absoluteString, "https://deploycenter.app/de/docs/repos/")
}
