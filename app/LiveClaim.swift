// Deploy Center — When "everything is live" is not known and must not be said: the window, the menu bar and
// Shortcuts say this sentence instead.

import Foundation

extension MainTexts {
    /// nil: it may be said. Now: a platform is switched on that the app cannot list.
    static func liveCaveat(providers: [ProviderInfo]) -> String? {
        let on = providers.filter(\.enabled)
        let hidden = on.filter { $0.platform == nil }.map(\.label)
        guard !hidden.isEmpty else { return nil }
        func list(_ names: [String]) -> String {
            names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + L(" and ", " und ") + names[names.count - 1]
        }
        let rest = list(hidden) + (hidden.count == 1 ? L(" is not shown here", " wird hier nicht gezeigt") : L(" are not shown here", " werden hier nicht gezeigt"))
        let shown = on.compactMap(\.platform).map(\.rawValue)
        guard !shown.isEmpty else { return rest }
        return list(shown) + (shown.count == 1 ? L(" is live; ", " ist live; ") : L(" are live; ", " sind live; ")) + rest
    }
}

extension Store {
    var liveCaveat: String? { MainTexts.liveCaveat(providers: providers) }
}
