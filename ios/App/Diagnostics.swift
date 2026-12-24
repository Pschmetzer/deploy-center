// Deploy Center for iPhone — the diagnostic text to share with support, and the size of the cache.
// Numbers and versions only: no project name, no domain, no key. No UI here: ios/Tests compiles this file.

import Foundation

enum Diagnostics {
    struct Facts {
        var version: String, build: String, system: String, language: String
        var projects: Int, failed: Int, waiting: Int, histories: Int, pins: Int, hidden: Int
        var listAt: Date?, offline: Bool, demo: Bool
        var vercelKey: Bool, renderKey: Bool, githubKey: Bool
        var errors: [String]
        var cacheBytes: Int
        /// The switches support asks about first, as yes/no and numbers only (IDEEN-74 ui 1297). Nil: not known.
        var lockOn: Bool? = nil
        var lockGraceMinutes = 0
        var strictKeys = false
        var notify = false
        var backgroundMinutesAgo: Int? = nil
        var lowPower = false
        var device = ""
        /// The managed configuration (MDM): whether there is one, how many values were wrong, the names of keys this
        /// version does not know (a typo of the IT), and the policy codes that apply. Never the values.
        var managed = false
        var managedProblems = 0
        var managedUnknown: [String] = []
        var policyCodes: [String] = []
        /// NetLog.report: calls, bytes, calls per refresh, failures by kind, the last calls normalized (IDEEN-74 I668, I732, I739).
        var network: [String] = []
        /// PrivacyMode.diagnosisLine (J796).
        var privacy = ""
        /// Whether a proxy is set on the device (I672); nil: not known.
        var proxy: Bool? = nil
        /// Approvals.diagnosticsLine per checked project: rules and result, never a name (IDEEN-74 248).
        var approvals: [String] = []
        /// auditLines: the audit log and the team file, one line each.
        var audit: [String] = []
    }

    /// How much the audit log holds, and the version of the team file it saw last: numbers and a shortened commit SHA,
    /// never a name or the file's content.
    static func auditLines(_ rows: [AuditLog.Row]) -> [String] {
        let refused = rows.filter { $0.event == AuditLog.Event.refused.rawValue }.count
        let sha = rows.last { !$0.teamFile.isEmpty && $0.teamFile.allSatisfy(\.isHexDigit) }?.teamFile.prefix(12)
        return ["Audit log: \(rows.count) entries, newest " + (rows.last.map { String($0.at.prefix(10)) } ?? "none"),
                "Policy: \(refused) refused in the log, team file " + (sha.map(String.init) ?? "not seen")]
    }

    static func report(_ f: Facts, now: Date = Date()) -> String {
        func yes(_ b: Bool) -> String { b ? "yes" : "no" }
        var lines = [
            "Deploy Center for iPhone \(f.version) (\(f.build))",
            "System: \(f.system) · language \(f.language)",
            "Projects: \(f.projects) (waiting \(f.waiting), failed \(f.failed))",
            "List read: " + (f.listAt.map { "\(max(0, Int(now.timeIntervalSince($0) / 60))) min ago" } ?? "never (no key or not loaded yet)")
                + (f.offline ? " · offline" : "") + (f.demo ? " · demo data" : ""),
            "Keys set: Vercel \(yes(f.vercelKey)), Render \(yes(f.renderKey)), GitHub \(yes(f.githubKey))",
            "Cache: \(size(f.cacheBytes, locale: Locale(identifier: "en_US_POSIX"))) · \(f.histories) deploy histories · \(f.pins) pinned · \(f.hidden) hidden",
        ]
        if let lock = f.lockOn {
            lines.append("Settings: lock \(yes(lock))" + (lock ? " (after \(f.lockGraceMinutes) min)" : "") + ", strict keys \(yes(f.strictKeys))"
                         + ", notifications \(yes(f.notify)), background check " + (f.backgroundMinutesAgo.map { "\($0) min ago" } ?? "never")
                         + ", Low Power Mode \(yes(f.lowPower))" + (f.device.isEmpty ? "" : ", \(f.device)"))
        }
        // Error texts can quote a name: only their number is shared, and the first words of each without digits or paths.
        if !f.errors.isEmpty {
            let hosts = errorsByHost(f.errors).map { "\($0.host) \($0.count)" }
            lines.append("Errors: \(f.errors.count)" + (hosts.isEmpty ? "" : " (" + hosts.joined(separator: ", ") + ")"))
        }
        if f.managed {
            var m = "Managed: yes · \(f.managedProblems) wrong values"
            let names = unknownNames(f.managedUnknown)
            if !names.isEmpty { m += " · unknown keys: " + names.joined(separator: ", ") }
            if !f.policyCodes.isEmpty { m += " · policy: " + f.policyCodes.joined(separator: ", ") }
            lines.append(m)
        }
        lines += f.audit
        if !f.privacy.isEmpty { lines.append(f.privacy) }
        if let p = f.proxy { lines.append("Proxy on the device: \(yes(p))") }
        lines += f.approvals.prefix(10)
        lines += f.network
        return lines.joined(separator: "\n")
    }

    /// Unknown MDM key names as they can be shown: letters, digits, _ . - only, at most 40 characters, at most 10.
    static func unknownNames(_ keys: [String]) -> [String] {
        keys.filter { $0.range(of: #"^[A-Za-z0-9_.-]{1,40}$"#, options: .regularExpression) != nil }.sorted().prefix(10).map { $0 }
    }

    static let hosts = ["Vercel", "Render", "GitHub"]
    /// How many error texts start with "Vercel:", "Render:" or "GitHub:", in that order, hosts without errors left out.
    /// Only the prefix is looked at: nothing of the text itself leaves this function.
    static func errorsByHost(_ errors: [String]) -> [(host: String, count: Int)] {
        hosts.compactMap { h in
            let n = errors.filter { $0.hasPrefix(h + ":") }.count
            return n > 0 ? (h, n) : nil
        }
    }

    /// "12 KB", "1,4 MB" in German, "1.4 MB" in English. From 1000 KB on it is shown in MB ("1.0 MB", not "1023 KB").
    /// The report passes en_US_POSIX, so it reads the same in every language.
    static func size(_ bytes: Int, locale: Locale = appLocale) -> String {
        let b = max(bytes, 0)
        if b < 1024 { return "\(b) B" }
        if b < 1000 * 1024 { return "\(b / 1024) KB" }
        let mb = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(b) / 1_048_576)
        return mb.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".") + " MB"
    }

    /// The bytes of files that exist; others count 0.
    static func bytes(of urls: [URL]) -> Int {
        urls.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? Int) ?? 0) }
    }
}
