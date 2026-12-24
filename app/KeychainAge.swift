// Deploy Center — When a key was last saved, from the keychain item's own dates. Only the dates are
// asked for, never the key, so nothing prompts.

import Foundation
import Security

enum KeychainAge {
    static func saved(_ service: String) -> Date? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecMatchLimit as String: kSecMatchLimitOne, kSecReturnAttributes as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let a = out as? [String: Any] else { return nil }
        return date(a)
    }

    /// Changed wins over created: a replaced key is a new key. Pure.
    static func date(_ attributes: [String: Any]) -> Date? {
        (attributes[kSecAttrModificationDate as String] ?? attributes[kSecAttrCreationDate as String]) as? Date
    }

    /// `seen` (TokenAge) with the real date of the Render key instead of the day the app first saw it. Pure.
    static func seeded(_ seen: [String: Double], render: Date?) -> [String: Double] {
        guard seen["render"] != nil, let render else { return seen }
        var out = seen; out["render"] = render.timeIntervalSince1970
        return out
    }
}
