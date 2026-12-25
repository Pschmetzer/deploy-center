// Deploy Center — Where a running deploy is: queue, build, going live. For the ring in the Dynamic Island.
// Pure, so ios/Tests can check it.

import Foundation

enum DeployStage {
    static let count = 3

    /// 1 queued, 2 building, 3 going live (only hosts that say so, such as Render); nil for every other state, so the ring
    /// never claims a step the host did not report.
    static func of(_ state: String) -> Int? {
        switch state.lowercased() {
        case "queued", "created", "initializing": 1
        case "building", "build_in_progress": 2
        case "update_in_progress", "pre_deploy_in_progress", "deploying": 3
        default: nil
        }
    }
}
