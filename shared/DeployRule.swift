// Deploy Center — The rule for "building", "failed" and "waiting", as `deploys changed` decides it
// (CHANGED_RULE in the script). Foundation only: the Mac app, the widgets and the iOS app compile it,
// and ios/test.sh checks it.

import Foundation

enum DeployRule {
    static let buildingStates: Set<String> = ["building", "queued", "initializing", "created", "build_in_progress",
                                             "update_in_progress", "pre_deploy_in_progress"]
    static let failedStates: Set<String> = ["error", "build_failed", "update_failed", "pre_deploy_failed", "canceled", "blocked"]

    /// Whether a deploy in <state> has ended. An unknown word does not count: following goes on.
    static func over(_ state: String) -> Bool {
        let s = state.lowercased()
        return failedStates.contains(s) || ["ready", "live", "deactivated"].contains(s)
    }

    /// The live or the newest attempt is still on its way.
    static func building(live: String?, latest: String?) -> Bool {
        [live, latest].compactMap { $0?.lowercased() }.contains { buildingStates.contains($0) }
    }

    /// The newest attempt failed (a canceled one does not count) and nothing builds.
    static func failed(latest: String?, building: Bool) -> Bool {
        guard !building, let s = latest?.lowercased() else { return false }
        return failedStates.contains(s) && s != "canceled"
    }

    /// There is something newer than what is live: by commit when both are known, else by time.
    /// Not while it builds, not when the branch could not be read, not when the branch is behind.
    static func changed(deployable: Bool, paused: Bool, building: Bool, readError: Bool, compareStatus: String?,
                        liveSha: String?, headSha: String?, liveAt: Date?, headAt: Date?) -> Bool {
        guard deployable, !paused, headSha != nil || headAt != nil, !building, !readError,
              compareStatus != "behind" else { return false }
        if let l = liveSha, let h = headSha { return !sameCommit(l, h) }
        if let h = headAt, let l = liveAt { return h > l }
        return false
    }

    /// One commit, one of the two possibly written short (7 characters against 40): a prefix either way.
    static func sameCommit(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        return x == y || (!x.isEmpty && !y.isEmpty && (x.hasPrefix(y) || y.hasPrefix(x)))
    }

    /// A project that has commits but no production deploy yet (no live commit, time or state). `changed` is false for it
    /// (there is nothing to compare with), yet it is not "up to date": its first deploy is waiting.
    static func neverDeployed(deployable: Bool, paused: Bool, building: Bool, readError: Bool,
                              liveSha: String?, liveAt: Date?, liveState: String?, headSha: String?, headAt: Date?) -> Bool {
        deployable && !paused && !building && !readError && liveSha == nil && liveAt == nil && liveState == nil
            && (headSha != nil || headAt != nil)
    }
}
