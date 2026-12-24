// Deploy Center — The rows the main list shows, as a Markdown list for a ticket or a chat (IDEEN-20 9):
// name, platform and the key figure. Masked in demo mode; only text goes to the clipboard.

import Foundation

@MainActor
enum ListMarkdown {
    static func figure(_ i: Item) -> String {
        switch Row.keyFigure(i) {
        case .failed: return L("failed", "fehlgeschlagen")
        case .waiting: return L("changes waiting", "Änderungen warten")
        case .unknown: return L("state unknown", "Stand unbekannt")
        case .lastDeploy: return L("live", "live")
        case .never: return L("never deployed", "nie deployt")
        }
    }

    /// The same lines with each waiting pull request below, linked: for a release message. In demo mode
    /// without links (they name the repo) and with stand-ins in the titles.
    static func textWithPRs(_ rows: [Item]) -> String {
        rows.map { i in
            let prs = (i.pendingList ?? []).map { p -> String in
                let title = Demo.on ? Demo.scrub(p.title, items: rows) : p.title
                let mark = i.repo.map { GitHost.prLabel($0, p.n) } ?? "#\(p.n)"
                if !Demo.on, let r = i.repo, let u = GitHost.prURL(r, p.n) { return "\n  - [\(mark)](\(u.absoluteString)) \(title)" }
                return "\n  - \(Demo.on ? "#\(p.n)" : mark) \(title)"
            }
            return text([i]) + prs.joined()
        }.joined(separator: "\n")
    }

    /// The rows shown as CSV, for a spreadsheet: quoted, and nothing that reads as a formula.
    static func csv(_ rows: [Item]) -> String {
        func q(_ s: String) -> String {
            let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return (["project,platform,state,waiting_commits"] + rows.map {
            [q(Demo.mask($0.name)), $0.platform.rawValue, q(figure($0)), String($0.pendingCommits ?? 0)].joined(separator: ",")
        }).joined(separator: "\n")
    }

    /// "- **web** · Vercel · failed", one line per row shown, in list order.
    static func text(_ rows: [Item]) -> String {
        rows.map { "- **\(Demo.mask($0.name))** · \($0.platform.rawValue) · " + figure($0) }.joined(separator: "\n")
    }
}
