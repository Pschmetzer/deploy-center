// Deploy Center for iPhone — Which two commits "compare with the deploy before" compares. Foundation only.

import Foundation

enum DeployCompare {
    /// The two commits between <r> and what is live, older one first (GitHub's compare lists what the second has on top):
    /// for an older deploy what a return to it would take away, for a newer one what is not live. Nil without both
    /// commits, or when they are the same.
    static func withLive(_ r: DeployRecord, in records: [DeployRecord]) -> (base: String, head: String)? {
        guard let i = records.firstIndex(where: { $0.id == r.id }), let j = records.firstIndex(where: \.current),
              let sha = r.sha, let live = records[j].sha, sha != live else { return nil }
        return i > j ? (sha, live) : (live, sha)
    }

    /// The commit of the deploy that was live before <r>: <records> are newest first; builds that never went live and
    /// redeploys of the same commit are passed over. Nil when the history does not reach that far.
    static func before(_ r: DeployRecord, in records: [DeployRecord]) -> String? {
        guard let sha = r.sha, let i = records.firstIndex(where: { $0.id == r.id }) else { return nil }
        return records[(i + 1)...].first { ($0.wasLive || $0.current) && $0.sha != nil && $0.sha != sha }?.sha
    }
}
