// Deploy Center for iPhone — Says when the role of this iPhone changed (MDM, a setting), and notes it in the audit log.
// An open question the new role does not allow is closed by `Asks.dropRefused`.

import Foundation

@MainActor
enum RoleWatch {
    /// The role the person was last told about.
    static let key = "lastSeenRole"

    static func check(_ store: PhoneStore, defaults: UserDefaults = .standard) {
        let now = Roles.current().role
        let old = defaults.string(forKey: key).flatMap(Roles.Role.init(rawValue:))
        // Written only on a change: a write posts the defaults notification that calls this again.
        guard old != now else { return }
        defaults.set(now.rawValue, forKey: key)
        guard let old else { return }
        AuditTrail.record(.init(at: Date(), event: .roleChanged, platform: "iPhone", name: "", detail: "role \(old.rawValue) → \(now.rawValue)"))
        store.say(L("Your role changed: you are now \(now.name).", "Deine Rolle hat sich geändert: Du bist jetzt \(now.name)."))
    }
}
