// An app opened straight from Downloads runs from a random AppTranslocation folder. A background job switched on
// there points at a path that is gone after a restart, so it is said at the start (the CLI refuses the job).

import AppKit

enum Translocation {
    static func isTranslocated(_ path: String) -> Bool { path.contains("/AppTranslocation/") }

    @MainActor static func warnIfNeeded(_ path: String = Bundle.main.bundlePath) {
        guard isTranslocated(path) else { return }
        let alert = NSAlert()
        alert.messageText = L("Move Deploy Center to Applications", "Zieh Deploy Center nach Programme")
        alert.informativeText = L("macOS runs it from a temporary place. Drag Deploy Center into the Applications folder and open it again; until then background jobs cannot be switched on.",
                                  "macOS startet es von einem temporären Ort. Zieh Deploy Center nach Programme und öffne es neu; bis dahin lassen sich keine Hintergrundjobs einschalten.")
        alert.runModal()
    }
}
