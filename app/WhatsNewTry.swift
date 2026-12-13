// Deploy Center — "Try it" behind a line of "What's new": the place in the Mac app the line is about.

import Foundation

enum WhatsNewTry: Equatable {
    case window(String)
    case settings(SettingsTab, String?)

    /// The first word found decides; lines about other parts (iPhone, CLI, hosts …) get no button.
    static func place(for line: String) -> WhatsNewTry? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("- ") else { return nil }
        let l = String(t.dropFirst(2)).lowercased()
        let others = ["iphone", "widget", "cli", "test", "provider", "integration", "host", "site", "script", "render", "fix"]
        if others.contains(where: { l.hasPrefix($0) }) { return nil }
        let places: [(String, WhatsNewTry)] = [
            ("speed mode", .settings(.deploy, "speed")), ("autofix", .settings(.claude, "autofix")),
            ("nightly", .settings(.claude, "nightly")), ("daily tasks", .window("presets")),
            ("scheduled tasks", .settings(.tasks, nil)), ("repo upkeep", .window("repos")),
            ("session control", .window("control")), ("cloud session", .window("sessions")),
            ("free disk space", .window("clean")), ("disk", .window("clean")), ("report", .window("report")),
            ("budget", .settings(.costs, nil)), ("background job", .settings(.deploy, "jobs")),
            ("settings", .settings(.general, "general")),
        ]
        return places.first { l.contains($0.0) }?.1
    }
}
