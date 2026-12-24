// Deploy Center — While a run of several deploys goes: "3 of 7 live · 1 failed" with a small bar in the footer.

import SwiftUI

struct BatchProgress: Equatable {
    let live: Int, failed: Int, total: Int

    /// Nil for fewer than two, or when nothing of the run is still on its way. Pure.
    static func of(_ states: [RunState]) -> BatchProgress? {
        guard states.count >= 2, states.contains(where: \.isActive) else { return nil }
        var live = 0, failed = 0
        for s in states {
            if case .done = s { live += 1 }
            if case .failed = s { failed += 1 }
        }
        return BatchProgress(live: live, failed: failed, total: states.count)
    }

    var text: String {
        L("\(live) of \(total) live", "\(live) von \(total) live") + (failed > 0 ? L(" · \(failed) failed", " · \(failed) fehlgeschlagen") : "")
    }
}

struct BatchProgressNote: View {
    @ObservedObject var store: Store

    var body: some View {
        let states: [RunState] = store.batch.compactMap { (p, id) in store.items[p]?.first { $0.id == id }?.state }
        if let b = BatchProgress.of(states) {
            HStack(spacing: 6) {
                ProgressView(value: Double(b.live + b.failed), total: Double(b.total)).frame(width: 60).accessibilityHidden(true)
                Text(b.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}
