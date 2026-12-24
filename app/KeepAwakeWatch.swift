// Deploy Center — what keeping awake watches besides the clock (KeepAwake.swift): Claude sessions at work, and the
// root watcher that turns sleep back on for a closed lid without a password window.

import Foundation

extension KeepAwake {
    /// Since when no session has worked, and whether that ends the session (five minutes). A list that could not be
    /// read (`working` nil) counts as working.
    nonisolated static func quiet(since: Date?, working: Bool?, now: Date) -> (since: Date?, over: Bool) {
        guard working == false else { return (nil, false) }
        let from = since ?? now
        return (from, now.timeIntervalSince(from) >= 300)
    }

    /// While this file is there and the app runs, the watcher leaves sleep off.
    nonisolated static var lidFlag: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.deploycenter.mac/lid-awake").path
    }
    /// Runs as root: waits until the flag ($1) is gone or the app ($2) no longer runs, then turns sleep back on.
    /// No end time in it: a session can be extended.
    nonisolated static let lidWatcher = #"while [ -e "$1" ] && /bin/kill -0 "$2" 2>/dev/null; do /bin/sleep 2; done; /usr/bin/pmset -a disablesleep 0"#

    /// The AppleScript behind the password window. Turning sleep off starts the watcher in the same call; its output
    /// is dropped, or `do shell script` would wait for it to end.
    nonisolated static func lidScript(off: Bool, flag: String, pid: Int32) -> String {
        var sh = "/usr/bin/pmset -a disablesleep \(off ? 1 : 0)"
        if off {
            sh += " && { /bin/sh -c \(ChatGPTHandover.quoted(lidWatcher)) lid-watch \(ChatGPTHandover.quoted(flag)) \(pid) >/dev/null 2>&1 & }"
        }
        let escaped = sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }
}
