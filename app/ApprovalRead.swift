// Deploy Center — how many approvals a guarded project still needs (`deploys team ask`), for the "why is it
// waiting" line of its row. The team file only says how many are asked for, not how many were given.

import Foundation

/// `deploys team ask <project> --json`, the part the line needs.
struct TeamAsk: Decodable, Equatable {
    struct Person: Decodable, Equatable { let user: String? }
    struct Groups: Decodable, Equatable { let need: Int; let have: [String] }
    let need: Int
    let ready: Bool
    /// The commit that was asked about: the head of the branch the team file names.
    var sha: String? = nil
    var have: [Person]? = nil
    var groups: Groups? = nil
    /// Approvals still open. 0 and not ready: someone asked for changes.
    var missing: Int { max(0, need - (have?.count ?? 0), groups.map { $0.need - $0.have.count } ?? 0) }
    /// Whether this answers for the commit a row shows (either side may not know it).
    func covers(_ head: String?) -> Bool {
        guard let head, let sha else { return true }
        return sha.hasPrefix(head) || head.hasPrefix(sha)
    }
}

extension Store {
    /// The last answer for this project and commit, nil while unknown. Asks again in the background after 3 minutes;
    /// `--no-journal`, as nobody is asked to approve here.
    func approvalRead(_ project: String, head: String?) -> TeamAsk? {
        let key = project + "@" + (head ?? "")
        if approvalsAsked[key].map({ Date().timeIntervalSince($0) > 180 }) ?? true {
            approvalsAsked[key] = Date()
            Task {
                let a = try? await Tool.json(["team", "ask", project, "--no-journal", "--json"], as: TeamAsk.self, timeout: 60, background: true)
                if approvalReads[key] != a { approvalReads[key] = a }
            }
        }
        return approvalReads[key].flatMap { $0.covers(head) ? $0 : nil }
    }
}
