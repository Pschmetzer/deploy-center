// Deploy Center for iPhone — Haptics for what was just confirmed, and the one switch for every vibration of the app:
// the end of a deploy (RootView's sensoryFeedback) asks `Haptics.on` as well.

import UIKit

@MainActor
enum Haptics {
    /// Off in the settings (IDEEN-72 C59): then neither the tap on a deploy nor the end of one vibrates.
    static let offKey = "hapticsOff"
    static var on: Bool { !UserDefaults.standard.bool(forKey: offKey) }
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static func generator(_ e: HapticEvent) -> UIImpactFeedbackGenerator {
        switch e {
        case .deploy: medium
        // A started rollback is no failure: a firm tap, not the system's "something is wrong".
        case .rollback: rigid
        case .undo: light
        }
    }
    /// Wakes the engine while a question is open, so the tap after Face ID comes at once and not a moment late.
    static func prepare(_ e: HapticEvent) { if on { generator(e).prepare() } }
    /// A small success tick for a confirmed settings change (same switch as the others).
    static func success() { if on { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    /// Before a question that stops something.
    static func warning() { if on { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
    static func play(_ e: HapticEvent) {
        guard on else { return }
        generator(e).impactOccurred()
    }
}
