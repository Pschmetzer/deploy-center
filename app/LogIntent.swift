// Deploy Center — The Shortcuts action "Show the build log": opens a project's newest build log in the app, the
// same way a failure's notification does (Store.pendingLog). It only reads; nothing is built or deployed.

import AppIntents

enum LogIntentText {
    /// Nil: the log can be shown. Else why not, for the action's error.
    @MainActor static func refusal(_ i: Item, logs: Bool?, demo: String) -> String? {
        guard logs != false else {
            return L("\(i.platform.rawValue) does not give build logs, so there is none for \(demo).",
                     "\(i.platform.rawValue) liefert keine Build-Logs, darum gibt es für \(demo) keins.")
        }
        guard i.lastAt != nil || i.state.isActive else {
            return L("\(demo) has no deploy yet, so there is no build log.", "\(demo) hat noch keinen Deploy, darum gibt es kein Build-Log.")
        }
        return nil
    }
}

struct ShowLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Show the build log"
    static let description = IntentDescription("Opens the newest build log of a project in Deploy Center. Starts nothing.")
    static let openAppWhenRun = true
    @Parameter(title: "Project") var project: ProjectEntity
    static var parameterSummary: some ParameterSummary { Summary("Show the build log of \(\.$project)") }

    @MainActor func perform() async throws -> some IntentResult {
        let s = try await IntentStore.ready()
        guard let i = s.item(key: project.id) else {
            throw IntentMessage(text: L("\(project.name) is no longer in Deploy Center.", "\(project.name) ist nicht mehr in Deploy Center."))
        }
        if let why = LogIntentText.refusal(i, logs: s.provider(i.platform)?.caps.logs, demo: Demo.mask(i.name)) { throw IntentMessage(text: why) }
        IntentStore.showWindow(s)
        await IntentStore.windowOpen()
        s.pendingLog = Store.key(i)
        return .result()
    }
}
