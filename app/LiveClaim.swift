// Deploy Center — When "everything is live" is not known and must not be said: the window, the menu bar and
// Shortcuts say this sentence instead.

import Foundation

extension MainTexts {
    /// Without gh no GitHub branch is read (and without glab or a GitLab token none at all), so nothing
    /// there counts as waiting.
    static func ghMissing(_ d: Doctor?, repos: [String?]) -> Bool {
        guard let d, !d.githubCli else { return false }
        return !(d.gitlabCli || d.gitlabLoggedIn) || repos.contains { $0 != nil && GitHost(repo: $0) == .github }
    }

    /// nil: it may be said. Else: waiting changes are not counted, or a platform is switched on that the
    /// app cannot list. `connected`: the platforms the app can read; only those may be called live (nil: all).
    static func liveCaveat(providers: [ProviderInfo], doctor: Doctor? = nil, repos: [String?] = [], connected: [Platform]? = nil) -> String? {
        if ghMissing(doctor, repos: repos) {
            return L("Waiting changes are not counted: GitHub CLI is missing", "Wartendes wird nicht gezählt: GitHub CLI fehlt")
        }
        let on = providers.filter(\.enabled)
        let hidden = on.filter { $0.platform == nil }.map(\.label)
        guard !hidden.isEmpty else { return nil }
        func list(_ names: [String]) -> String {
            names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + L(" and ", " und ") + names[names.count - 1]
        }
        let rest = list(hidden) + (hidden.count == 1 ? L(" is not shown here", " wird hier nicht gezeigt") : L(" are not shown here", " werden hier nicht gezeigt"))
        let shown = on.compactMap(\.platform).filter { connected?.contains($0) ?? true }.map(\.rawValue)
        guard !shown.isEmpty else { return rest }
        return list(shown) + (shown.count == 1 ? L(" is live; ", " ist live; ") : L(" are live; ", " sind live; ")) + rest
    }
}

extension Store {
    var ghMissing: Bool { MainTexts.ghMissing(doctor, repos: allItems.map(\.repo)) }
    /// Why one project's "nothing waits" is not known; nil when it is.
    func uncounted(_ i: Item) -> String? { MainTexts.liveCaveat(providers: [], doctor: doctor, repos: [i.repo]) }
    var liveCaveat: String? {
        MainTexts.liveCaveat(providers: providers, doctor: doctor, repos: allItems.map(\.repo), connected: Platform.allCases.filter { canLoad($0) })
    }
}
