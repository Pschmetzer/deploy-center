// Deploy Center for iPhone — Haptics for what was just confirmed. The end of a deploy (done or failed) has its
// own, from the message (RootView).

import UIKit

@MainActor
enum Haptics {
    static func play(_ e: HapticEvent) {
        switch e {
        case .deploy: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .rollback: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}
