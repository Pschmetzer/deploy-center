// Deploy Center for iPhone — Two lines of the deploy question: who wrote what waits, and what CI says.

import Foundation

enum WaitingAuthors {
    /// "Commits by ada, bo, cy and 2 more"; newest first, each name once; nil without a name.
    static func line(_ authors: [String]) -> String? {
        var seen = Set<String>()
        let names = authors.map { TextSafety.clean($0) }.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(3).joined(separator: ", "), more = names.count - 3
        return more > 0 ? L("Commits by \(shown) and \(more) more", "Commits von \(shown) und \(more) weiteren")
                        : L("Commits by \(shown)", "Commits von \(shown)")
    }

    static func checks(_ c: OpenPull.Checks) -> String {
        switch c {
        case .passed: L("Checks of the newest commit passed.", "Die Prüfungen des neuesten Commits sind bestanden.")
        case .running: L("Checks of the newest commit are still running.", "Die Prüfungen des neuesten Commits laufen noch.")
        case .failed: L("Checks of the newest commit failed.", "Die Prüfungen des neuesten Commits sind fehlgeschlagen.")
        }
    }
}
