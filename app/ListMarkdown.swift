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

    /// "- **web** · Vercel · failed", one line per row shown, in list order.
    static func text(_ rows: [Item]) -> String {
        rows.map { "- **\(Demo.mask($0.name))** · \($0.platform.rawValue) · " + figure($0) }.joined(separator: "\n")
    }
}
