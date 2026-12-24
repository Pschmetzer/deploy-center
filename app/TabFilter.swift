// Deploy Center — "Changed only", remembered per tab.

import Foundation

enum TabFilter {
    /// The tabs' own choices, one "tab=1" or "tab=0" a line; a tab without one follows "onlyChanged".
    /// Whoever sets the filter for the whole window (menu bar, notification) removes this.
    static let key = "onlyChangedTabs"

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }

    static func value(_ saved: String, tab: String, fallback: Bool) -> Bool {
        saved.split(separator: "\n").first { $0.hasPrefix(tab + "=") }.map { $0.hasSuffix("=1") } ?? fallback
    }

    static func setting(_ saved: String, tab: String, on: Bool) -> String {
        (saved.split(separator: "\n").map(String.init).filter { !$0.hasPrefix(tab + "=") } + [tab + (on ? "=1" : "=0")]).joined(separator: "\n")
    }
}
