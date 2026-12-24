// Deploy Center for iPhone — Auto-deploy that was off and is on again was switched outside this app: since every push
// builds (and costs) again, it is said and noted (PhoneStoreAutoDeploy.swift).

import Foundation

enum AutoDeployWatch {
    /// Projects that had auto-deploy off at the last read and have it on now. A project seen for the first time is none.
    static func backOn(old: [PhoneProject], new: [PhoneProject]) -> [PhoneProject] {
        let off = Set(old.filter { !$0.autoDeploy }.map(\.key))
        return new.filter { $0.autoDeploy && off.contains($0.key) }
    }
}
