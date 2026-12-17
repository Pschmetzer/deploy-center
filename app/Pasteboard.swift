// Deploy Center — One way to put text on the clipboard.

import AppKit

enum Pasteboard {
    /// Seconds a concealed text (key, code) stays on the clipboard.
    static let clearAfter: TimeInterval = 60

    /// Replaces the clipboard with `text`. `concealed` marks it for clipboard managers that honour
    /// org.nspasteboard.ConcealedType (keys and codes): they do not keep it in their history.
    static func copy(_ text: String, concealed: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard concealed else { return }
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        // A key or code does not stay on the clipboard: after a minute it goes, if nothing else was copied since.
        let count = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + clearAfter) {
            if NSPasteboard.general.changeCount == count { NSPasteboard.general.clearContents() }
        }
    }
}
