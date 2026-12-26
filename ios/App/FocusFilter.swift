// Deploy Center for iPhone — A Focus filter (Settings → Focus → a Focus → Focus filters → Deploy Center):
// while that Focus is on, the background check reports only failed builds, only pinned projects, or nothing. It only holds
// notes back.

import AppIntents

struct NotesFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Deploy Center notifications"
    static let description = IntentDescription("While this Focus is on, fewer notifications come through.")

    @Parameter(title: "Only failures", default: false) var failuresOnly: Bool

    @Parameter(title: "Mute all", default: false) var muteAll: Bool

    /// The pinned projects are the person's own group.
    @Parameter(title: "Only pinned projects", default: false) var pinnedOnly: Bool

    var displayRepresentation: DisplayRepresentation {
        let what = failuresOnly ? L("Only failures", "Nur Fehler") : L("All notifications", "Alle Mitteilungen")
        return DisplayRepresentation(title: "\(muteAll ? L("Muted", "Stumm") : pinnedOnly ? what + L(", pinned only", ", nur angeheftete") : what)")
    }

    /// Called when the Focus turns on (with the choice) and off (with the default, which lifts it).
    func perform() async throws -> some IntentResult {
        FocusNotes.store(failuresOnly: failuresOnly, muteAll: muteAll, pinnedOnly: pinnedOnly)
        return .result()
    }
}
