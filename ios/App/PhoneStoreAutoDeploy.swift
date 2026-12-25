// Deploy Center for iPhone — Says and logs an auto-deploy that was switched on again (AutoDeployWatch.swift).

import Foundation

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
