// Deploy Center — Review queue (`deploys review-queue`, lib/x-review-queue.sh): the open pull requests that have a
// ready preview, each with its preview addresses, as a Markdown list on the clipboard from the command palette (⌘K,
// "Copy the review queue"). Reads only.

import AppKit

struct ReviewItem: Decodable, Equatable {
    struct Preview: Decodable, Equatable { let project: String; let platform: String; let url: String }
    let repo: String
    let number: String
    let title: String
    let author: String?
    let draft: Bool
    let url: String?
    let previews: [Preview]
}

enum ReviewQueue {
    /// The list `deploys review-queue --json` prints; empty for anything else. Pure.
    static func parse(_ data: Data?) -> [ReviewItem] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ReviewItem].self, from: data)) ?? []
    }

    /// The same Markdown the CLI prints with --markdown, without its heading. Pure.
    static func markdown(_ items: [ReviewItem]) -> String {
        items.map { i in
            var head = "- [\(i.repo)#\(i.number)](\(i.url ?? "")) \(i.title)"
            if i.draft { head += " (draft)" }
            if let a = i.author { head += " — @\(a)" }
            let rows = i.previews.isEmpty ? ["  - no preview yet"] : i.previews.map { "  - \($0.project): \($0.url)" }
            return ([head] + rows).joined(separator: "\n")
        }.joined(separator: "\n")
    }

    /// The toast after copying. Pure.
    static func toast(_ n: Int) -> String {
        switch n {
        case 0: return L("Nothing to review: no open pull request has a ready preview", "Nichts zu prüfen: kein offener Pull Request hat eine fertige Vorschau")
        case 1: return L("1 pull request with its previews copied", "1 Pull Request mit Vorschauen kopiert")
        default: return L("\(n) pull requests with their previews copied", "\(n) Pull Requests mit Vorschauen kopiert")
        }
    }

    @MainActor static func copy(_ store: Store) async {
        let items = parse(try? await Tool.run(["review-queue", "--json"], timeout: 180))
        if !items.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(markdown(items), forType: .string)
        }
        store.show(Store.Toast(text: toast(items.count), ok: !items.isEmpty))
    }
}
