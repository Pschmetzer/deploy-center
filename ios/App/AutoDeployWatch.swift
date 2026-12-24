// Deploy Center for iPhone — Auto-deploy that was off and is on again was switched outside this app: it is said
// and noted in the audit log, since every push builds (and costs) again.

import Foundation

enum AutoDeployWatch {
    /// Projects that had auto-deploy off at the last read and have it on now. A project seen for the first time is none.
    static func backOn(old: [PhoneProject], new: [PhoneProject]) -> [PhoneProject] {
        let off = Set(old.filter { !$0.autoDeploy }.map(\.key))
        return new.filter { $0.autoDeploy && off.contains($0.key) }
    }
}

extension PhoneStore {
    func noteAutoDeployBackOn(old: [PhoneProject], new: [PhoneProject]) {
        let found = AutoDeployWatch.backOn(old: old, new: new)
        for p in found {
            AuditTrail.record(.init(at: Date(), event: .autoDeployOn, platform: p.provider.rawValue, name: p.shownName, detail: "auto-deploy on"))
        }
        if let first = found.first {
            say(L("\(first.shownName): auto-deploy was switched on again outside this app.",
                  "\(first.shownName): Auto-Deploy wurde außerhalb dieser App wieder eingeschaltet."), error: true, project: first.key)
        }
    }
}
