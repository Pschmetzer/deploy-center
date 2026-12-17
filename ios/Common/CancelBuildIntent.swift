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
#endif
