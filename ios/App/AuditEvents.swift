// The audit log's entries for events beyond a deploy (ideas 74 items 311, 325–330): the chain restarted after a break,
// an app update, a change of the managed configuration (which keys; a secret's value never), the team file that was read,
// observer mode and the app lock. Pure logic (Foundation only, tested by ios/Tests/audit-tests.swift): it builds the
// entries, AuditTrail writes them. The details are English on purpose: the log is read by auditors and scripts.

import Foundation

extension AuditLog {
    /// Item 311: when the chain of `text` is broken at lines no `chain.restarted` line names yet, the entry that names
    /// them. It is appended as usual (linked to the last line), so the log can go on while the break stays visible.
    static func restartEntry(for text: String, at: Date, device: String = "") -> Entry? {
        let c = verify(text)
        let open = c.broken.filter { !c.noted.contains($0) }
        guard !open.isEmpty else { return nil }
        let list = open.prefix(20).map(String.init).joined(separator: ", ") + (open.count > 20 ? " …" : "")
        return Entry(at: at, event: .chainRestarted, platform: "iPhone", name: "",
                     detail: "The link before line \(list) did not match; the log goes on from line \(c.lines).",
                     device: device, brokenAt: Array(open.prefix(100)), brokenSeq: open.prefix(100).compactMap { seqOfLine($0, in: text) })
    }

    /// The `seq` of line n (from 1) of the text, nil when it has none.
    static func seqOfLine(_ n: Int, in text: String) -> Int? {
        let ls = text.split(separator: "\n", omittingEmptySubsequences: false)
        return n >= 1 && n <= ls.count ? seq(of: String(ls[n - 1])) : nil
    }

    /// Item 325: nil when nothing changed or there was no version before (a new install writes no update).
    static func appUpdated(from old: String?, to new: String, at: Date) -> Entry? {
        guard let o = old?.trimmingCharacters(in: .whitespaces), !o.isEmpty, o != new else { return nil }
        return Entry(at: at, event: .appUpdated, platform: "iPhone", name: "", detail: "\(o) → \(new)")
    }

    /// Item 326: the keys whose value changed, were added or removed, sorted. A secret key (or one whose name sounds like
    /// one: token, password, auth, credential, key, cert, dsn, cookie, session …) is named without its values; other values
    /// are written short. nil when nothing changed.
    static func managedChanged(old: [String: String], new: [String: String], secret: Set<String> = [], at: Date) -> Entry? {
        let keys = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.sorted()
        guard !keys.isEmpty else { return nil }
        func hidden(_ k: String) -> Bool {
            secret.contains(k) || ["token", "secret", "password", "passwd", "pwd", "key", "pin", "auth", "credential", "cert", "dsn", "cookie", "session"].contains { k.lowercased().contains($0) }
        }
        func short(_ v: String?) -> String { v.map { $0.count > 40 ? String($0.prefix(40)) + "…" : $0 } ?? "–" }
        let parts = keys.map { k in hidden(k) ? "\(k) (value not logged)" : "\(k): \(short(old[k])) → \(short(new[k]))" }
        return Entry(at: at, event: .managedChanged, platform: "iPhone", name: "", detail: parts.joined(separator: "; "))
    }

    /// Item 327: the team file that was read. A SHA that is no SHA is left out (the line still says which repository).
    static func teamLoaded(repo: String, sha: String?, at: Date) -> Entry {
        let h = sha.flatMap(commitSHA)
        return Entry(at: at, event: .teamLoaded, platform: "GitHub", name: "",
                     detail: "deploy-center.json from \(repo)" + (h.map { " at \($0.prefix(12))" } ?? ""), teamFile: h)
    }

    /// Item 329: from: where the switch came from (this phone, the managed configuration, the team file).
    static func observerChanged(on: Bool, from: String, at: Date) -> Entry {
        Entry(at: at, event: .observerChanged, platform: "iPhone", name: "", detail: "Observer mode \(on ? "on" : "off") (\(from))")
    }

    /// A key set, swapped or removed on this phone, named by fingerprint only; nil when it stayed the same.
    static func keyChanged(platform: String, old: String?, new: String, at: Date) -> Entry? {
        func mark(_ v: String) -> String? {
            v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : KeyPolicy.fingerprint(v)
        }
        switch (old.flatMap(mark), mark(new)) {
        case (nil, let now?): return Entry(at: at, event: .keyAdded, platform: platform, name: "", detail: "Key \(now)")
        case (let was?, nil): return Entry(at: at, event: .keyRemoved, platform: platform, name: "", detail: "Key \(was)")
        case (let was?, let now?) where was != now:
            return Entry(at: at, event: .keyReplaced, platform: platform, name: "", detail: "Key \(was) -> \(now)")
        default: return nil
        }
    }

    /// Item 330: the app lock or strict protection switched; switching one off is said plainly.
    static func lockChanged(_ what: String, on: Bool, at: Date) -> Entry {
        Entry(at: at, event: .lockChanged, platform: "iPhone", name: "", detail: "\(what) \(on ? "on" : "OFF")")
    }

    /// Item 328: a deploy's entry with the commit of the team file whose rules applied.
    static func withRules(_ e: Entry, teamFile: String?) -> Entry {
        var x = e; x.teamFile = teamFile.flatMap(commitSHA); return x
    }

    /// Item 196: the approvals a production deploy was checked with: each approver, how (review, label) and when, for
    /// the commit. by: who deployed. Empty approvals write "none" (the refusal has its own line).
    static func approvalSeen(project: String, platform: String, sha: String?, approvals: [TeamRules.Approval], need: Int,
                             by: String, at: Date) -> Entry {
        let list = approvals.prefix(10).map { a in "\(a.user) (\(a.via)" + (a.at.map { ", \($0)" } ?? "") + ")" }
        let detail = "approvals \(approvals.count)/\(need): " + (list.isEmpty ? "none" : list.joined(separator: "; "))
        return Entry(at: at, event: .approvalSeen, platform: platform, name: project, detail: detail, by: by, sha: sha)
    }

    /// Item 278: how this phone was paired with a Mac ("iCloud" or "QR code"), and the Mac's hash, never its name.
    static func macPaired(via: String, macHash: String, at: Date) -> Entry {
        let h = String(macHash.filter { $0.isHexDigit }.prefix(12))
        return Entry(at: at, event: .macPaired, platform: "iPhone", name: "", detail: "Paired with a Mac via \(via)" + (h.isEmpty ? "" : " (\(h))"))
    }

    /// Item 279: the diagnostics were shared; how many lines, never their text.
    static func diagnosticsExported(lines: Int, at: Date) -> Entry {
        Entry(at: at, event: .diagnosticsExported, platform: "iPhone", name: "", detail: "Diagnostics shared (\(lines) lines)")
    }
}
