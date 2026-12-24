import SwiftUI

extension View {
    /// What leaves the app as the MDM allows it: greys out a share control when the organization turned off the share
    /// sheet, or the <action> itself. Every ShareLink carries it (ios/Tests/check-managed-config.py).
    func managedShare(_ action: ManagedConfig.Action = .share) -> some View {
        disabled(ManagedConfig.current.refusal(.share) != nil || ManagedConfig.current.refusal(action) != nil)
    }
}
