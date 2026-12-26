// Deploy Center — the list `deploys snippets list --json` prints: the person's own short replies to sessions. The Mac
// reads it from the script, the iPhone gets it over the remote channel ("snippets.list").

import Foundation

enum ReplySnippets {
    /// At most ten non-empty one-line texts; empty for anything that is not such a list. Pure.
    static func parse(_ data: Data?) -> [String] {
        guard let data, let all = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(all.filter { !$0.isEmpty && !$0.contains(where: \.isNewline) }.prefix(10))
    }
}
