// Deploy Center for iPhone — Haptics for what was just confirmed. The end of a deploy (done or failed) has its
// own, from the message (RootView).

import UIKit

@MainActor
enum Haptics {
    /// Off in the settings (IDEEN-72 C59): then neither the tap on a deploy nor the end of one vibrates.
    static let offKey = "hapticsOff"
    static var on: Bool { !UserDefaults.standard.bool(forKey: offKey) }
    /// A small success tick for a confirmed settings change (same switch as the others).
    static func success() { if on { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func play(_ e: HapticEvent) {
        guard on else { return }
        switch e {
        case .deploy: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .rollback: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}
