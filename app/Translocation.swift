// Deploy Center — Opened straight from Downloads, macOS runs the app from a random AppTranslocation folder. A
// background job would name that folder and stop working after a restart, so the app says so once per launch and the
// script refuses to install such a job (deploys, refuse_translocated).

import AppKit

enum Translocation {
    static func isTemporary(_ path: String) -> Bool { path.contains("/AppTranslocation/") }

    static var message: String {
        L("Drag Deploy Center to Applications and open it again.", "Zieh Deploy Center nach Programme und öffne es neu.")
    }

    @MainActor static func warnIfTemporary(_ path: String = Bundle.main.bundlePath) {
        guard isTemporary(path) else { return }
        let a = NSAlert()
        a.messageText = message
        a.informativeText = L("macOS runs it from a temporary place. Background jobs cannot be switched on from there: they would stop after a restart.",
                              "macOS startet es von einem temporären Ort. Hintergrund-Jobs lassen sich von dort nicht einschalten: Sie würden nach einem Neustart nicht mehr laufen.")
        a.addButton(withTitle: "OK")
        a.runModal()
    }
}
