// The bridge from SwiftUI's Dynamic Type size to the pure rules in AdaptiveLayout.swift, and one stack that follows them,
// so the toast, the undo bar, Siri's card and the calendar stack at the same sizes.

import SwiftUI

extension AdaptiveLayout.TextScale {
    init(_ size: DynamicTypeSize) {
        switch size {
        case .xSmall: self = .xSmall
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        case .xLarge: self = .xLarge
        case .xxLarge: self = .xxLarge
        case .xxxLarge: self = .xxxLarge
        case .accessibility1: self = .accessibility1
        case .accessibility2: self = .accessibility2
        case .accessibility3: self = .accessibility3
        case .accessibility4: self = .accessibility4
        case .accessibility5: self = .accessibility5
        // A size a later iOS adds: rather stacked than cut off.
        @unknown default: self = .accessibility5
        }
    }
}

extension EnvironmentValues {
    /// The text size as AdaptiveLayout's scale.
    var textScale: AdaptiveLayout.TextScale { AdaptiveLayout.TextScale(dynamicTypeSize) }
}

/// Side by side while the text size allows it (`AdaptiveLayout.timeBesideName`), else under each other.
struct AdaptiveStack<Content: View>: View {
    @Environment(\.textScale) private var scale
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content
    var body: some View {
        if AdaptiveLayout.timeBesideName(scale) {
            HStack(spacing: spacing) { content() }
        } else {
            VStack(alignment: .leading, spacing: spacing / 2) { content() }
        }
    }
}
