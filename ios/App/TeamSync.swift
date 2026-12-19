// Deploy Center for iPhone — Which team rules a decision uses (1266, 1272, 1273). The phone reads deploy-center.json itself
// (TeamRules); that is the main way and does not depend on the Mac. The team block of the Mac's snapshot (shared/
// DeploySnapshotTeam.swift) only fills in while the phone has not read the file, and only while it is younger than an
// hour; else there are no rules to decide with, and the policy refuses (fail closed). Where the two say different
// things, the phone says so. Pure logic.

import Foundation

enum TeamSync {
    enum Source: Equatable {
        /// The phone's own reading, at that time.
        case phone(Date)
        /// The Mac's block, at the time the Mac read it.
        case mac(Date)
        /// Neither: the Mac's block is too old or missing, and the phone has not read the file.
        case none
    }

    static func pick(phoneAt: Date?, mac: DeploySnapshot.Team?, now: Date) -> Source {
        if let p = phoneAt { return .phone(p) }
        if let m = mac, m.fresh(at: now) { return .mac(m.at) }
        return .none
    }

    /// For Policy.Context.teamAt: the Mac's time (so `team.stale` counts), nil for the phone's own reading.
    static func teamAt(_ s: Source) -> Date? { if case .mac(let at) = s { return at }; return nil }

    /// Where the Mac's block and the phone's own reading of the rules differ now: freeze, window, role.
    static func differences(mac m: DeploySnapshot.Team, rules r: TeamRules.Rules, managedRole: ManagedConfig.Role?, now: Date,
                            local: TimeZone = .current) -> [String] {
        var out: [String] = []
        let frozen = TeamRules.activeFreeze(r.freeze, now: now) != nil
        if frozen != (m.freezeUntil != nil) {
            out.append(frozen ? L("This iPhone sees a freeze; the Mac did not.", "Dieses iPhone sieht einen Freeze, der Mac nicht.")
                              : L("The Mac saw a freeze; this iPhone does not.", "Der Mac sah einen Freeze, dieses iPhone nicht."))
        }
        if let open = m.windowOpen, let w = r.window, !w.isEmpty, TeamRules.windowOpen(w, now: now, local: local) != open {
            out.append(open ? L("The Mac saw the window open; this iPhone sees it closed.", "Der Mac sah das Fenster offen, dieses iPhone geschlossen.")
                            : L("The Mac saw the window closed; this iPhone sees it open.", "Der Mac sah das Fenster geschlossen, dieses iPhone offen."))
        }
        if let a = m.role, let b = managedRole?.rawValue, a != b {
            out.append(L("Role on the Mac: \(a); on this iPhone: \(b).", "Rolle am Mac: \(a); auf diesem iPhone: \(b)."))
        }
        return out
    }

    /// How old the Mac's rules are, for the screen.
    static func age(_ m: DeploySnapshot.Team, now: Date) -> String {
        let min = max(0, Int(now.timeIntervalSince(m.at) / 60))
        if min < 60 { return L("team rules from the Mac, \(min) min old", "Teamregeln vom Mac, \(min) Min. alt") }
        return L("team rules from the Mac are \(min / 60) h old: not used", "Teamregeln vom Mac sind \(min / 60) Std. alt: nicht genutzt")
    }
}
