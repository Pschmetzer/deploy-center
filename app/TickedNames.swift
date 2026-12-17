// Deploy Center — ⇧⌘C copies the names of the ticked projects, one per line, e.g. for a note about the
// deploy (IDEEN-19 10). Masked in demo mode; only text goes to the clipboard, nothing starts.

import Foundation

enum TickedNames {
    /// The ticked projects' names as shown, one per line, each once, in list order; nil when none is ticked.
    static func text(_ selected: [Item]) -> String? {
        var seen = Set<String>(), lines: [String] = []
        for i in selected {
            let n = Demo.mask(i.name)
            if seen.insert(n).inserted { lines.append(n) }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
