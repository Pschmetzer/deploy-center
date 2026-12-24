// Deploy Center — The words of the widgets in the right language. Shared so ios/test.sh can check them.

import Foundation

/// The words in the app's language: the one the snapshot names (Mac: Settings → Language; iPhone: the
/// app's language), read once per entry; without one, the system's.
struct Words {
    let german: Bool
    init(_ snap: DeploySnapshot?) {
        german = DeploySnapshot.localized(snap?.language, "en", "de") == "de"
    }
    init(german: Bool) { self.german = german }
    func callAsFunction(_ en: String, _ de: String) -> String { german ? de : en }
    func n(_ n: Int, _ one: (String, String), _ many: (String, String)) -> String {
        "\(n) " + (n == 1 ? self(one.0, one.1) : self(many.0, many.1))
    }
    /// The app's name and the mark on demo data: the same in both languages.
    var appName: String { "Deploy Center" }
    var demoMark: String { "Demo" }
    /// A widget's filter found no row in a list that was cut short.
    var notListed: String { self("Not in the short list: open the app", "Nicht in der Kurzliste: App öffnen") }
    /// Projects whose branch could not be read.
    func unknownState(_ count: Int) -> String { self("\(count) with unknown state", "\(count) mit unbekanntem Stand") }
    /// Numbers, money and times in the language of the words; the region still sets the formats.
    var locale: Locale {
        var c = Locale.Components(locale: .current)
        c.languageComponents = .init(identifier: german ? "de" : "en")
        return Locale(components: c)
    }
    /// After this long without a new snapshot the numbers are greyed and marked as old.
    static let staleAfter: TimeInterval = 3 * 3600
    /// While a build runs the picture changes within minutes, so a snapshot that old is already "old" for the widget.
    static let staleAfterBuilding: TimeInterval = 10 * 60
    static func staleLimit(building: Int) -> TimeInterval { building > 0 ? staleAfterBuilding : staleAfter }
}
