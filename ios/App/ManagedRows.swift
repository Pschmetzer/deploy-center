// Deploy Center for iPhone — What the page "Managed settings" lists: every key the company's MDM set for this app, in the
// order of the AppConfig form, with its value as text (IDEEN-74 E388). AppConfig has no key for a secret (a value there is
// readable by every MDM admin), so nothing is hidden; long values are cut. Unknown keys come last, by name only.
// Which switches in Settings the MDM holds (E383): pure, so ios/Tests checks it.

import Foundation

enum ManagedRows {
    struct Row: Equatable {
        var name: String
        var value: String
        /// A key this app does not know (a typo in the profile, or a key of a newer version).
        var unknown = false
    }

    static func rows(_ d: [String: Any]?) -> [Row] {
        guard let d, !d.isEmpty else { return [] }
        let known = ManagedConfig.keys.map(\.name)
        var out = known.compactMap { k in d[k].map { Row(name: k, value: text($0)) } }
        out += d.keys.filter { !known.contains($0) }.sorted().map { Row(name: $0, value: "", unknown: true) }
        return out
    }

    static func text(_ v: Any) -> String {
        let s: String
        if let n = v as? NSNumber, String(cString: n.objCType) == "c" { s = n.boolValue ? L("on", "an") : L("off", "aus") }
        else if let b = v as? Bool { s = b ? L("on", "an") : L("off", "aus") }
        else if let a = v as? [Any] { s = a.map(text).joined(separator: ", ") }
        else if let m = v as? [String: Any] { s = m.keys.sorted().map { "\($0): \(text(m[$0]!))" }.joined(separator: ", ") }
        else { s = "\(v)" }
        let clean = TextSafety.clean(s)
        return clean.count > 160 ? String(clean.prefix(159)) + "…" : clean
    }

    /// The Settings switches the MDM holds: their key in UserDefaults → the text under them.
    enum Held: String, CaseIterable { case lock = "lockOnOpen", biometricsOnly, hideNames = "maskNames", lockGrace = "lockGraceMinutes" }

    static func held(_ c: ManagedConfig) -> Set<Held> {
        var h = Set<Held>()
        if c.requireAppLock == true { h.insert(.lock) }
        if c.biometricsOnly == true { h.insert(.biometricsOnly) }
        if c.hideProjectNames == true { h.insert(.hideNames) }
        if c.maxLockGraceMinutes != nil { h.insert(.lockGrace) }
        return h
    }

    static func note(_ c: ManagedConfig) -> String {
        guard let org = c.organizationName else { return L("Set by your organization", "Von deiner Organisation festgelegt") }
        return L("Set by \(org)", "Von \(org) festgelegt")
    }
}
