// Deploy Center for iPhone — "Cancel" on the Live Activity of a running deploy. It opens the app, which asks for
// Face ID, Touch ID or the code exactly as its own Cancel button does. Compiled into the app and the widget
// extension: the app sets the handler, the extension only names the intent.

#if os(iOS)
import AppIntents

struct CancelBuildIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Cancel the build"
    static let description = IntentDescription("Cancels a running build after Face ID. Starts nothing.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let isDiscoverable = false
    @Parameter(title: "Project") var key: String

    init() {}
    init(key: String) { self.key = key }

    @MainActor static var handler: ((String) async -> Void)?

    @MainActor func perform() async throws -> some IntentResult {
        await Self.handler?(key)
        return .result()
    }
}

/// "Log" on the Live Activity of a failed deploy: opens the app at that project's build log. Reads only.
struct OpenLogIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open the build log"
    static let description = IntentDescription("Opens the log of a failed build. Changes nothing.")
    static let openAppWhenRun: Bool = true
    static let isDiscoverable = false
    @Parameter(title: "Project") var key: String

    init() {}
    init(key: String) { self.key = key }

    @MainActor static var handler: ((String) -> Void)?

    @MainActor func perform() async throws -> some IntentResult {
        Self.handler?(key)
        return .result()
    }
}

/// "Check now" on the widget and in Control Center: the app reads the lists again in the background and writes
/// the widget's snapshot. A LiveActivityIntent only because that runs in the app's process without opening it; the
/// widget extension holds no keys.
struct ReloadListIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Check now"
    static let description = IntentDescription("Reads your projects again without opening the app. Starts nothing.")
    static let isDiscoverable = false

    @MainActor static var handler: (() async -> Void)?

    @MainActor func perform() async throws -> some IntentResult {
        await Self.handler?()
        return .result()
    }
}

/// "Close" on a Live Activity whose state is not known any more (the app was not running to update it). Runs in the
/// app's process without opening it; ends that one activity.
struct DismissActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Close the activity"
    static let description = IntentDescription("Removes a deploy from the lock screen. Changes nothing at the host.")
    static let isDiscoverable = false
    @Parameter(title: "Activity") var activityID: String

    init() {}
    init(activityID: String) { self.activityID = activityID }

    @MainActor static var handler: ((String) -> Void)?

    @MainActor func perform() async throws -> some IntentResult {
        Self.handler?(activityID)
        return .result()
    }
}
#endif
