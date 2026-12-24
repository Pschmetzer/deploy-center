// Deploy Center — where a click on a reminder itself leads. `Notify.remind` names no project, so the id and what the
// note carries say it: a session or a pull request.

import Foundation

enum NotifyTarget {
    /// The cloud session's page, the session window, or the pull request (several: the list). nil: the main window,
    /// as for every other note. Pure.
    static func url(id: String, info: [AnyHashable: Any]) -> URL? {
        if id.hasPrefix("sessions-") { return (info["url"] as? String).flatMap(URL.init(string:)) ?? URL(string: "deploycenter://sessions") }
        if id.hasPrefix("control-") {
            // "control-asking-<session>", "control-stuck-<session>:<reason>": the row to mark. "control-memory" names none.
            let parts = id.split(separator: "-", maxSplits: 2)
            var link = URLComponents(string: "deploycenter://control")
            if parts.count == 3 { link?.queryItems = [URLQueryItem(name: "session", value: String(parts[2].prefix { $0 != ":" }))] }
            return link?.url
        }
        if id.hasPrefix("desktop-session") { return URL(string: "deploycenter://hub") }
        // A pairing request of an iPhone: it is answered in Settings.
        if id.hasPrefix("pair-") { return URL(string: "deploycenter://settings/iphone") }
        guard id.hasPrefix("prs-") else { return nil }
        // "prs-conflict:owner/name#12:<head>"; a bundle of several has no such part.
        guard let r = id.range(of: "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+", options: .regularExpression) else { return URL(string: "deploycenter://prs") }
        return URL(string: "https://github.com/" + id[r].replacingOccurrences(of: "#", with: "/pull/"))
    }
}
