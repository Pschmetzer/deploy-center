// Deploy Center — SwiftUI runs what hangs on a Group on the views inside it. While the `if` inside shows nothing
// there is no view, so a `.task` that would fetch what to show never runs and the part stays empty for good.

import SwiftUI

extension View {
    /// Keeps one view of no size beside this one, for `.task`, `.onAppear` and `.onReceive` written after it.
    func alwaysThere() -> some View {
        VStack(spacing: 0) { Color.clear.frame(width: 0, height: 0); self }
    }
}
