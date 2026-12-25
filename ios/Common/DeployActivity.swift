// Deploy Center for iPhone — The Live Activity of a deploy started in the app (lock screen, Dynamic Island).
// Built into the app (starts and updates it) and the widget extension (draws it): ios/Common is in both targets.
// Local only: updates come while the app runs; after that it says when it was last updated.

#if os(iOS)
import ActivityKit
import Foundation

struct DeployActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case running, live, failed, unknown }
        var phase: Phase
        /// The provider's state in words ("Building", "Build failed"), in the app's language.
        var words: String
        var updated: Date
        /// The usual build time of the project in seconds, from its history: the lock screen draws a bar over it.
        /// Nil: not known (older app, or less than three builds read).
        var expected: TimeInterval? = nil
        /// 1 queue, 2 build, 3 going live (DeployStep), for the ring. Nil: not known, a rollback or "Deploy all".
        var step: Int? = nil
    }
    let project: String
    let platform: String
    let started: Date
    let rollback: Bool
    /// The app's language when it started: the extension cannot read the app's choice.
    let german: Bool
    /// The project's key ("Vercel/prj_…") for the link; nil in activities from an older app.
    var key: String? = nil
    /// The project's domain, for "Open domain" once it is live; nil when unknown.
    var domain: String? = nil
    /// The commits this deploy takes live; nil when unknown and for a rollback.
    var commits: Int? = nil

    /// After this long without an update iOS marks the activity as stale; the view then says "open the app".
    static let staleAfter: TimeInterval = 90
}
#endif
