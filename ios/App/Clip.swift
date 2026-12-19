// Deploy Center for iPhone — Every copy to the pasteboard goes through here: it stays on this device (no Universal
// Clipboard to a Mac or iPad nearby) and expires: logs, diagnostics and lists after 2 minutes, a name, a domain or a SHA
// after 10. With the MDM's managedPasteboard every copy expires after 2 minutes. ios/Tests/check-pasteboard.py keeps
// other code from writing to UIPasteboard directly.

import UIKit
import UniformTypeIdentifiers

enum Clip {
    static func minutes(log: Bool, managed: Bool) -> Double { log || managed ? 2 : 10 }

    /// <log>: build logs, diagnostics, lists and reports (more to leak than one name).
    static func copy(_ text: String, log: Bool = false) {
        let m = minutes(log: log, managed: ManagedConfig.current.managedPasteboard == true)
        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(m * 60)])
    }

    static func copy(_ url: URL) { copy(url.absoluteString) }
}
