// Deploy Center for iPhone — Shortcuts: "Follow a build". Starts the Live Activity of a build that already runs.
// It starts no build and no deploy.

import AppIntents

struct FollowBuildIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Follow a build"
    static let description = IntentDescription("Shows a running build as a Live Activity. Starts nothing.")
    /// The app follows the build while it is open: there is no push.
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    /// Empty: the first running build.
    @Parameter(title: "Project") var project: ProjectEntity?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = PhoneStore.shared
        store.forgetKeptTokens()
        await store.refreshLink()
        await store.reload()
        guard let p = store.projects.first(where: { $0.building && (project == nil || $0.key == project?.id) }), !store.demo else {
            throw IntentRejected(text: L("No build is running.", "Gerade läuft kein Build."))
        }
        // Not awaited: following takes as long as the build.
        Task { await store.followBuild(p) }
        let name = PhoneStore.hideNames ? L("the build", "den Build") : p.shownName
        return .result(dialog: IntentDialog(stringLiteral: L("Following \(name).", "Ich verfolge \(name).")))
    }
}
