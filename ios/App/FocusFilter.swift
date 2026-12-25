// Deploy Center for iPhone — A Focus filter (Settings → Focus → a Focus → Focus filters → Deploy Center):
// while that Focus is on, the background check reports only failed builds. It only holds notes back.

import AppIntents

struct NotesFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Deploy Center notifications"
    static let description = IntentDescription("While this Focus is on, only failed builds are reported.")

    @Parameter(title: "Only failures", default: false) var failuresOnly: Bool

    @Parameter(title: "Mute all", default: false) var muteAll: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(muteAll ? L("Muted", "Stumm") : failuresOnly ? L("Only failures", "Nur Fehler") : L("All notifications", "Alle Mitteilungen"))")
    }

    /// Called when the Focus turns on (with the choice) and off (with the default, which lifts it).
    func perform() async throws -> some IntentResult {
        FocusNotes.store(failuresOnly: failuresOnly, muteAll: muteAll)
        return .result()
    }
}
