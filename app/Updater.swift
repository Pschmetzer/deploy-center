// Deploy Center — where the app comes from. Updates themselves are Sparkle's work (SoftwareUpdate.swift):
// it reads https://deploycenter.app/appcast.xml, checks the EdDSA signature and Apple's code signature,
// and swaps the app. This file has no Sparkle in it, so the tests can compile it without the framework.

import Foundation
import Combine

enum Updater {
    static let repo = "Pschmetzer/deploy-center"
    static let bundleID = "app.deploycenter.mac"
    static let feed = "https://deploycenter.app/appcast.xml"
    static var runningVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    /// The old daily check had its own switch ("checkUpdates"); it still decides, on by default.
    static func automaticChecks(_ stored: Any?) -> Bool { stored as? Bool ?? true }
    /// Sparkle's restart waits while deploys are queued or building; a check without them goes on.
    static func postponeRestart(busy: Bool) -> Bool { busy }
}

/// What the main window says about a found update: Sparkle's own dialog is modal and easy to click away.
/// SoftwareUpdate (which has Sparkle) fills it in; the window only reads it, so the tests can compile it.
@MainActor
final class UpdateNotice: ObservableObject {
    static let shared = UpdateNotice()
    /// The version Sparkle found and that is not installed yet; nil when none is known.
    @Published var version: String?
    /// Opens Sparkle's dialog again ("Show update"); set by SoftwareUpdate.
    var show: (() -> Void)?

    /// "Version 1.4 is available – installed when no deploy is running." (the line in the notice area)
    static func line(version: String) -> String {
        L("Version \(version) is available – installed when no deploy is running.",
          "Version \(version) ist verfügbar – wird installiert, wenn kein Deploy läuft.")
    }
}
