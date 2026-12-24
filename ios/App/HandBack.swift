// Deploy Center for iPhone — "Hand the device back" (ideas 74 A61, Art. 17): does what Wipe.plan says and answers
// with the report. Always behind Face ID, whatever the lock settings say.

import Foundation

extension PhoneStore {
    /// nil when the person did not confirm: then nothing was deleted.
    func handBack() async -> String? {
        guard await authenticate(L("Delete everything this app keeps on this device", "Alles löschen, was diese App auf diesem Gerät speichert")) else { return nil }
        let d = UserDefaults.standard
        let present = Bundle.main.bundleIdentifier.flatMap { d.persistentDomain(forName: $0) }.map { Array($0.keys) } ?? []
        let plan = Wipe.plan(accounts: [], present: present)
        removeAllKeys()
        let failed = plan.keychain.filter { !Keychain.set($0, "") }.count
        RemoteIdentity.forget()
        let auditKept = !AuditTrail.clear()
        for k in plan.defaults { d.removeObject(forKey: k) }
        // The defaults just went, and with them the choice not to use the Mac's keys.
        if linked != nil { ignoreLink = true }
        return Wipe.report(plan, auditKept: auditKept, keysFailed: failed)
    }
}
