// Deploy Center — The rows the main list shows, as a Markdown list for a ticket or a chat (IDEEN-20 9):
// name, platform and the key figure. Masked in demo mode; only text goes to the clipboard.

import Foundation

@MainActor
enum ListMarkdown {
    static func figure(_ i: Item) -> String {
        switch Row.keyFigure(i) {
        case .failed: return L("failed", "fehlgeschlagen")
        case .waiting: return L("changes waiting", "Änderungen warten")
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

    /// "- **web** · Vercel · failed", one line per row shown, in list order.
    static func text(_ rows: [Item]) -> String {
        rows.map { "- **\(Demo.mask($0.name))** · \($0.platform.rawValue) · " + figure($0) }.joined(separator: "\n")
    }
}
