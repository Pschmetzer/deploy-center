// Deploy Center — the session a notification click asks for in the sessions window: scrolled to, tinted, and not
// left out by the search or a filter.

import SwiftUI

extension SessionControlText {
    /// `shown`, plus the marked session on top when the search or a filter leaves it out.
    static func withMarked(_ marked: String?, _ shown: [ControlSession], of all: [ControlSession]) -> [ControlSession] {
        guard let s = all.first(where: { $0.session == marked }), !shown.contains(where: { $0.session == marked }) else { return shown }
        return [s] + shown
    }
}

/// The list's scroll view; goes to the marked row once it is there.
struct MarkedScroll<Content: View>: View {
    let marked: String?
    let loaded: Bool
    @ViewBuilder let content: Content
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content }
                .task(id: "\(loaded) \(marked ?? "")") {
                    // The rows of a window that just opened are laid out a moment later.
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if let marked { proxy.scrollTo(marked, anchor: .center) }
                }
        }
        .onDisappear { SessionControlStore.shared.marked = nil }
    }
}
