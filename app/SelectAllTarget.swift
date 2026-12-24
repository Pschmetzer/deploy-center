// Deploy Center — ⌘A ticks projects in the main window, except where somebody types: there it selects the text.

import AppKit
import WebKit

enum SelectAllTarget {
    /// Whether ⌘A belongs to what has the keyboard: a field being typed in, a text, or a web page (the docked browser).
    @MainActor static func isText(_ responder: NSResponder?) -> Bool {
        if responder is NSText { return true }
        var view = responder as? NSView
        while let v = view {
            if v is WKWebView { return true }
            view = v.superview
        }
        return false
    }
}
