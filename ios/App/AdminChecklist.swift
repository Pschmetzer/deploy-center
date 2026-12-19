// Deploy Center for iPhone — The checklist for a company start (1166): is the device management set, is there a team file
// without errors, does anything need an approval, is the file guarded by branch protection and CODEOWNERS, does the audit
// log hold? Pure logic: what GitHub and the device said is handed in. Also the CODEOWNERS match for the team file (1179),
// the same rule as `deploys team doctor` (lib/x-policy.sh, policy_codeowners).

import Foundation

enum AdminChecklist {
    struct Input: Equatable {
        var managed = ManagedConfig()
        /// nil: no deploy-center.json found in the repos this phone reads.
        var teamPath: String?
        var teamProblems: [String] = []
        var approvalsSomewhere = false
        var observers = 0
        /// The default branch's protection: nil when it could not be read (no admin rights).
        var branchProtected: Bool?
        /// The text of CODEOWNERS (.github/, the root or docs/), nil when there is none.
        var codeowners: String?
        var auditEntries = 0
        var auditChainOK = true
    }

    struct Item: Equatable {
        var id: String
        /// true: done, false: to do, nil: cannot be told from here.
        var ok: Bool?
        var en: String, de: String
        var text: String { L(en, de) }
    }

    static func items(_ i: Input) -> [Item] {
        var out: [Item] = []
        out.append(Item(id: "mdm", ok: i.managed.isManaged,
                        en: i.managed.isManaged ? "Managed by \(i.managed.organizationName ?? "your organization")" : "No managed app configuration (MDM) set",
                        de: i.managed.isManaged ? "Verwaltet von \(i.managed.organizationName ?? "deiner Organisation")" : "Keine verwaltete App-Konfiguration (MDM) gesetzt"))
        if !i.managed.problems.isEmpty {
            out.append(Item(id: "mdm.problems", ok: false, en: "\(i.managed.problems.count) MDM value(s) could not be used", de: "\(i.managed.problems.count) MDM-Wert(e) nicht nutzbar"))
        }
        out.append(Item(id: "team", ok: i.teamPath != nil && i.teamProblems.isEmpty,
                        en: i.teamPath == nil ? "No deploy-center.json found" : (i.teamProblems.isEmpty ? "deploy-center.json reads without errors" : "deploy-center.json has \(i.teamProblems.count) error(s)"),
                        de: i.teamPath == nil ? "Keine deploy-center.json gefunden" : (i.teamProblems.isEmpty ? "deploy-center.json ohne Fehler" : "deploy-center.json hat \(i.teamProblems.count) Fehler")))
        out.append(Item(id: "approvals", ok: i.approvalsSomewhere,
                        en: i.approvalsSomewhere ? "Approvals are needed for production" : "No project needs an approval",
                        de: i.approvalsSomewhere ? "Produktion braucht Freigaben" : "Kein Projekt braucht eine Freigabe"))
        out.append(Item(id: "roles", ok: i.observers > 0 || i.managed.role != nil,
                        en: "Roles: \(i.observers) observer(s)\(i.managed.role.map { ", this device: \($0.rawValue)" } ?? "")",
                        de: "Rollen: \(i.observers) Beobachter\(i.managed.role.map { ", dieses Gerät: \($0.rawValue)" } ?? "")"))
        out.append(Item(id: "branch", ok: i.branchProtected,
                        en: i.branchProtected == nil ? "Branch protection could not be read" : (i.branchProtected! ? "The default branch is protected" : "The default branch is not protected"),
                        de: i.branchProtected == nil ? "Branch-Schutz nicht lesbar" : (i.branchProtected! ? "Der Default-Branch ist geschützt" : "Der Default-Branch ist nicht geschützt")))
        if let w = warning(codeowners: i.codeowners, path: i.teamPath ?? "deploy-center.json") {
            out.append(Item(id: "codeowners", ok: false, en: w.en, de: w.de))
        } else {
            out.append(Item(id: "codeowners", ok: true, en: "CODEOWNERS guards the team file", de: "CODEOWNERS schützt die Teamdatei"))
        }
        out.append(Item(id: "audit", ok: i.auditEntries > 0 && i.auditChainOK,
                        en: i.auditEntries == 0 ? "The audit log is empty" : (i.auditChainOK ? "The audit log holds \(i.auditEntries) linked entries" : "The audit log chain is broken"),
                        de: i.auditEntries == 0 ? "Das Audit-Log ist leer" : (i.auditChainOK ? "Das Audit-Log hat \(i.auditEntries) verkettete Einträge" : "Die Kette des Audit-Logs ist gebrochen")))
        return out
    }

    /// How many items are done, of those that can be told.
    static func score(_ items: [Item]) -> (done: Int, of: Int) {
        let known = items.filter { $0.ok != nil }
        return (known.filter { $0.ok == true }.count, known.count)
    }

    /// The owners CODEOWNERS gives <path> (a file at the root): the last matching line wins. nil: no line matches.
    static func owners(_ text: String, path: String) -> [String]? {
        var found: [String]?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard var pat = parts.first, !pat.hasSuffix("/") else { continue }
            if pat.hasPrefix("/") { pat.removeFirst() }
            if pat.hasPrefix("**/") { pat.removeFirst(3) }
            if glob(pat, path) { found = Array(parts.dropFirst()) }
        }
        return found
    }

    /// * and ? as in a shell (for a file at the root, ** is the same as *).
    static func glob(_ pattern: String, _ s: String) -> Bool {
        let p = Array(pattern), t = Array(s)
        func m(_ i: Int, _ j: Int) -> Bool {
            if i == p.count { return j == t.count }
            if p[i] == "*" { var k = j; while true { if m(i + 1, k) { return true }; if k == t.count { return false }; k += 1 } }
            if j < t.count, p[i] == "?" || p[i] == t[j] { return m(i + 1, j + 1) }
            return false
        }
        return m(0, 0)
    }

    /// The warning when the team file has no owner in CODEOWNERS (1179), or nil.
    static func warning(codeowners: String?, path: String) -> (en: String, de: String)? {
        guard let text = codeowners else {
            return ("No CODEOWNERS file: anyone who can push can change the team rules.", "Keine CODEOWNERS-Datei: Wer pushen kann, kann die Teamregeln ändern.")
        }
        if let o = owners(text, path: path), !o.isEmpty { return nil }
        return ("CODEOWNERS does not cover \(path): add a line for the team admins.", "CODEOWNERS deckt \(path) nicht ab: eine Zeile für die Team-Admins ergänzen.")
    }
}
