// Deploy Center — VoiceOver rotor "Errors" for the build log: from error line to error line.

import AppKit

@MainActor
final class LogErrorRotor: NSObject, @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    private let ranges: () -> [NSRange]
    private weak var view: NSTextView?

    init(ranges: @escaping () -> [NSRange]) { self.ranges = ranges }

    func attach(to tv: NSTextView) {
        view = tv
        tv.setAccessibilityCustomRotors([NSAccessibilityCustomRotor(label: L("Errors", "Fehler"), itemSearchDelegate: self)])
    }

    /// The error line after (or before) the one VoiceOver is on; with none yet, the first (or last).
    nonisolated static func next(after at: Int?, forward: Bool, in ranges: [NSRange]) -> NSRange? {
        guard let at, at != NSNotFound else { return forward ? ranges.first : ranges.last }
        return forward ? ranges.first { $0.location > at } : ranges.last { $0.location < at }
    }

    func rotor(_ rotor: NSAccessibilityCustomRotor, resultFor p: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let view, let r = Self.next(after: p.currentItem?.targetRange.location, forward: p.searchDirection == .next, in: ranges()) else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: view)
        result.targetRange = r
        return result
    }
}
