// Deploy Center for iPhone — the audit log: what was done on this phone, one JSON line per action, in the format of the
// Mac journal (`deploys journal`), so the same tools read it: each line carries the SHA-256 of the line before it
// (prevHash), and `DEPLOYS_JOURNAL=<file> deploys journal verify` checks the chain of a file exported from the phone.
// Details pass through LogMask first; a detail that cannot be masked is not stored. Never a key, never a token.
// Foundation only: ios/Tests checks it, and tests/ios-rule-tests.sh lets the CLI verify a file this code wrote.

import Foundation

enum AuditLog {
    /// What happened. The code is stable (filters, exports, MDM reports); the result is the journal's word for it.
    enum Event: String, CaseIterable {
        case deployStarted = "deploy.started"
        case rollbackStarted = "rollback.started"
        case cancelled = "deploy.cancelled"
        case verified = "deploy.verified"         // the check after going live was confirmed (requireVerify, IDEEN-74 914)
        case refused = "policy.refused"
        case keyAdded = "key.added"
        case keyRemoved = "key.removed"
        case keyChecked = "key.checked"
        case keyReplaced = "key.replaced"         // a rotation: the old fingerprint replaced by the new one
        case keysRewritten = "key.rewritten"      // strict protection switched: every key written again
        case keySuspected = "key.suspected"       // "this key might be known": deleted, revocation page opened
        case accessReviewed = "access.reviewed"   // the list of keys was looked at and confirmed (access review)
        case identityChanged = "identity.changed" // another login than last time on a host
        case accessLost = "access.lost"           // a host refused a key that worked before: cache cleared
        case settingsImported = "settings.imported"
        case settingsExported = "settings.exported"
        case managedChanged = "managed.changed"
        case lockChanged = "lock.changed"
        case unlockFailed = "unlock.failed"
        case exported = "audit.exported"
        case incidentStarted = "incident.started"
        case incidentEnded = "incident.ended"
        /// The role on this phone changed (ideas 74 B111).
        case roleChanged = "role.changed"
        /// A production deploy through a freeze or a closed window, with a reason (B132).
        case breakGlass = "deploy.breakglass"
        /// The follow-up note of a break-glass deploy (IDEEN-74 K864, as `deploys change ack`).
        case followup = "deploy.followup"
        /// Data this app deleted by its retention periods or on request, with what and how many (J726, J789).
        case dataDeleted = "data.deleted"
        /// The chain was found broken: this line names the broken lines and links on from the last line (IDEEN-74 311).
        case chainRestarted = "chain.restarted"
        /// The app was updated: the version before and now (325).
        case appUpdated = "app.updated"
        /// The team file was read: its repository and the commit of the file, so it is clear which rules applied (327).
        case teamLoaded = "team.loaded"
        /// Observer mode was switched on or off (329).
        case observerChanged = "observer.changed"
        /// A project's auto-deploy was switched on again outside this app.
        case autoDeployOn = "autodeploy.on"
        case note = "note"
        /// The connection broke while a deploy was asked for: it may or may not have started (1480).
        case unclear = "deploy.unclear"
        /// What became of an unclear start, with the attempt it answers (1481).
        case clarified = "deploy.clarified"
        /// An account's label changed (1457).
        case accountRelabeled = "account.relabeled"
        /// The approvals a production deploy was checked with: who, when, which commit, from where (IDEEN-74 196).
        case approvalSeen = "approval.seen"
        /// This phone was paired with a Mac, through iCloud or a QR code (278).
        case macPaired = "mac.paired"
        /// The diagnostics were shared (279).
        case diagnosticsExported = "diagnostics.exported"

        /// The word `deploys journal` uses in `result` (its list: live, preview, rollback, forced, failed, skipped,
        /// cancelled, other, note …). A start is "other", as the Mac writes it: the outcome comes from the host.
        var result: String {
            switch self {
            case .deployStarted: return "other"
            case .rollbackStarted: return "rollback"
            case .cancelled: return "cancelled"
            case .refused: return "skipped"
            case .breakGlass: return "forced"
            default: return "note"
            }
        }
    }

    struct Entry: Equatable {
        var at: Date
        var event: Event
        var platform: String   // the host's label (Vercel, Render, GitHub) or "iPhone" for the app itself
        var name: String       // the project, or "" for the app
        var detail: String
        var by: String = ""    // the host login that acted, when known
        var changeClass: ChangeClass? = nil   // of a deploy: emergency, normal or standard (IDEEN-74 906)
        var ticket: String? = nil             // the change ticket, as `deploys deploy --ticket` writes it (K857)
        /// This install's device hash (deviceHash), so a Mac that imports logs of several phones can tell them apart (1279).
        var device: String = ""
        /// The commit of a deploy or rollback (IDEEN-74 308): its SHA is always written, its title only when the
        /// setting "Log commit titles" is on (`line(_:prevLine:titles:)`): a title can name a customer or a plan.
        var sha: String? = nil
        var commitTitle: String? = nil
        /// The account's label (a customer, a team), never a key or a key's id: it stays when the account is removed (1453, 1456).
        var account: String = ""
        /// A random id of one deploy attempt, made on the phone (1482): an unclear start and its answer share it.
        var attempt: String = ""
        /// The commit of the team file whose rules applied to this deploy (IDEEN-74 328).
        var teamFile: String? = nil
        /// Of `chain.restarted`: the lines whose link before them did not match (311).
        var brokenAt: [Int] = []
        /// The `seq` of those lines: unlike a line number it stays the same when the log is shortened from the front.
        var brokenSeq: [Int] = []
        /// The phone's offset from UTC in seconds when the line was written (IDEEN-74 280): `at` stays UTC.
        var utcOffset: Int? = nil
    }

    /// A stable, anonymous id of this install: the first 12 hex digits of the SHA-256 of a random id kept on the phone.
    /// No serial number, no name: the same phone gives the same hash, and the hash names nothing.
    static func deviceHash(installID: String) -> String { String(SHA256.hex("deploy-center-device:" + installID).prefix(12)) }

    static let source = "iphone"
    /// The format version of a line (`v`). Raised only when a field changes its meaning, not when one is added.
    static let formatVersion = 1
    /// A detail longer than this is cut: the log is for who did what, not for build logs.
    static let maxDetail = 500

    static func stamp(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: Date(timeIntervalSince1970: d.timeIntervalSince1970.rounded(.down)))
    }

    /// The masked detail; nil when masking is unavailable (the line is then written with a placeholder, never raw).
    static func clean(_ s: String) -> String? {
        let one = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        guard let m = LogMask.mask(one) else { return nil }
        return m.count > maxDetail ? String(m.prefix(maxDetail)) + "…" : m
    }

    static let notStored = "[detail not stored: it could not be masked]"
    static let titleNotLogged = "[commit title not logged]"
    /// The UserDefaults key of the setting "Log commit titles" (off unless switched on).
    static let titlesKey = "auditLogCommitTitles"

    /// A commit SHA as written: 7 to 40 hex digits, lower case; anything else is not written.
    static func commitSHA(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        guard (7...40).contains(t.count), t.allSatisfy({ $0.isHexDigit }) else { return nil }
        return t
    }

    static func hash(ofLine line: String) -> String { SHA256.hex(line + "\n") }

    /// "+01:00", "-05:30", "+00:00" (IDEEN-74 280).
    static func offsetText(_ seconds: Int) -> String {
        let m = abs(seconds) / 60
        return (seconds < 0 ? "-" : "+") + String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// Who acted (IDEEN-74 283): the GitHub login of the key, else "device" (this phone, nobody named).
    static func actor(login: String?) -> String {
        let l = (login ?? "").trimmingCharacters(in: .whitespaces)
        return l.isEmpty ? "device" : l
    }

    /// One line, without its newline. prevLine: the last line of the file as written (nil for the first line).
    /// titles: the setting "Log commit titles" (`titlesKey`, off by default): without it a commit title is not written,
    /// and a detail that quotes it has the title replaced.
    static func line(_ e: Entry, prevLine: String?, titles: Bool = false) -> String? {
        var detail = e.detail
        let title = (e.commitTitle ?? "").split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if !titles, title.count >= 3 { detail = detail.replacingOccurrences(of: title, with: titleNotLogged) }
        var o: [String: Any] = [
            "at": stamp(e.at), "platform": e.platform, "name": clean(e.name) ?? "[name not stored]",
            "result": e.event.result, "seconds": NSNull(), "detail": detail.isEmpty ? "" : (clean(detail) ?? notStored),
            "source": source, "event": e.event.rawValue,
            "prevHash": prevLine.map { hash(ofLine: $0) as Any } ?? NSNull(),
            // IDEEN-74 281: a count that only goes up, next to the time (which the phone's clock can move).
            "seq": seq(of: prevLine).map { $0 + 1 } ?? 1,
            // IDEEN-74 317: the format of the line. A reader keeps what it does not know (318); a new field is no new version.
            "v": formatVersion,
        ]
        if !e.by.isEmpty { o["by"] = clean(e.by) ?? "" }
        if let c = e.changeClass { o["changeClass"] = c.rawValue }
        if let t = e.ticket.flatMap({ Ticket.find(in: $0) }) { o["ticket"] = t }
        if !e.device.isEmpty { o["device"] = String(e.device.prefix(32)) }
        if let h = e.sha.flatMap(commitSHA) { o["sha"] = h }
        if let h = e.teamFile.flatMap(commitSHA) { o["teamFile"] = h }
        if !e.brokenAt.isEmpty { o["brokenAt"] = Array(e.brokenAt.filter { $0 > 0 }.prefix(100)) }
        if !e.brokenSeq.isEmpty { o["brokenSeq"] = Array(e.brokenSeq.filter { $0 > 0 }.prefix(100)) }
        if titles, !title.isEmpty { o["commitTitle"] = clean(String(title.prefix(200))) ?? notStored }
        if !e.attempt.isEmpty { o["attempt"] = String(e.attempt.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40)) }
        if !e.account.isEmpty { o["account"] = clean(String(e.account.prefix(80))) ?? "" }
        if let off = e.utcOffset, abs(off) <= 14 * 3600 { o["tz"] = offsetText(off) }
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// The `seq` of a line; nil for no line, a line without one (written before 281) or one that cannot be read.
    static func seq(of line: String?) -> Int? {
        guard let l = line, let o = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any],
              let n = o["seq"] as? NSNumber, String(cString: n.objCType) != "c" else { return nil }
        return n.intValue
    }

    /// The last complete line of a file's text (a cut last line without its newline is still a line: the Mac ends it first).
    static func lastLine(_ text: String) -> String? {
        let ls = text.split(separator: "\n", omittingEmptySubsequences: true)
        return ls.last.map(String.init)
    }

    /// The text with the entry added. A cut last line gets its newline first, as journal_add does.
    static func appending(_ e: Entry, to text: String) -> String? {
        var t = text
        if !t.isEmpty && !t.hasSuffix("\n") { t += "\n" }
        guard let l = line(e, prevLine: lastLine(t)) else { return nil }
        return t + l + "\n"
    }

    /// Keeps the last `keep` lines. The first line left is not checked (as on the Mac, which shortens from the front).
    static func trimmed(_ text: String, keep: Int) -> String {
        let ls = text.split(separator: "\n", omittingEmptySubsequences: true)
        guard ls.count > keep, keep > 0 else { return text }
        return ls.suffix(keep).joined(separator: "\n") + "\n"
    }

    struct Check: Equatable {
        var lines = 0, linked = 0, unlinked = 0
        var broken: [Int] = []      // line numbers (from 1) whose link to the line before does not match
        var unreadable: [Int] = []  // lines that are no JSON object
        /// Lines whose time is earlier than the line before (IDEEN-74 282): the phone's clock went back. The chain still
        /// holds, so ok stays true; the times of those lines are not to be trusted.
        var backwards: [Int] = []
        /// Lines whose seq is not the one before plus 1 (281): a line in between is missing, or two were swapped.
        /// Lines without a seq (older ones) are not counted either way.
        var seqGaps: [Int] = []
        /// Broken lines that a later `chain.restarted` line names (311), and the lines that name them. The chain is
        /// still broken there (ok stays false): the log only says that the break was seen and work went on.
        var noted: [Int] = []
        var restarts: [Int] = []
        var ok: Bool { broken.isEmpty }
    }

    /// The same check as `deploys journal verify`: the first line is not checked.
    static func verify(_ text: String) -> Check {
        var c = Check(), prev: String?, prevAt: Date?, prevSeq: Int?
        var seqAt: [Int: Int] = [:]
        if text.isEmpty { return c }
        for (i, sub) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let l = String(sub)
            if l.isEmpty && i > 0 && sub.endIndex == text.endIndex { break }
            c.lines += 1
            let obj = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any]
            if obj == nil { c.unreadable.append(c.lines) }
            if let p = prev {
                if let ph = obj?["prevHash"] as? String, !ph.isEmpty {
                    if ph == hash(ofLine: p) { c.linked += 1 } else { c.broken.append(c.lines) }
                } else { c.unlinked += 1 }
            }
            let sq = (obj?["seq"] as? NSNumber).flatMap { String(cString: $0.objCType) == "c" ? nil : $0.intValue }
            if let p = prevSeq, let n = sq, n != p + 1 { c.seqGaps.append(c.lines) }
            prevSeq = sq
            prev = l
            if let n = sq { seqAt[c.lines] = n }
            // A restart counts only when its own link holds, and only for breaks before it. It names them by seq
            // (which survives shortening from the front); a line number only when it carries no seq.
            if obj?["event"] as? String == Event.chainRestarted.rawValue, c.broken.last != c.lines {
                func ints(_ k: String) -> [Int]? { (obj?[k] as? [Any]).map { $0.compactMap { ($0 as? NSNumber)?.intValue } } }
                let named: [Int]
                if let seqs = ints("brokenSeq") { named = c.broken.filter { b in seqAt[b].map(seqs.contains) ?? false } }
                else { named = ints("brokenAt") ?? [] }
                let seen = named.filter { $0 < c.lines && c.broken.contains($0) && !c.noted.contains($0) }
                if !seen.isEmpty { c.noted += seen; c.restarts.append(c.lines) }
            }
            // Whole seconds in UTC as stamp writes them; a line without a readable time leaves the last one as it was.
            if let s = obj?["at"] as? String, let at = ISO8601DateFormatter().date(from: s) {
                if let p = prevAt, at < p { c.backwards.append(c.lines) }
                prevAt = at
            }
        }
        return c
    }

    struct Row: Equatable {
        var at, event, result, platform, name, by, detail: String
        var account = ""
        /// Shown on the entry's own screen only.
        var sha = "", ticket = "", changeClass = "", teamFile = "", commitTitle = ""
    }

    static func rows(_ text: String) -> [Row] {
        text.split(separator: "\n").compactMap { l in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any] else { return nil }
            func s(_ k: String) -> String { o[k] as? String ?? "" }
            return Row(at: s("at"), event: s("event"), result: s("result"), platform: s("platform"), name: s("name"), by: s("by"), detail: s("detail"), account: s("account"),
                       sha: s("sha"), ticket: s("ticket"), changeClass: s("changeClass"), teamFile: s("teamFile"), commitTitle: s("commitTitle"))
        }
    }

    /// A field for a spreadsheet: quoted, and a leading = + - @ (or tab/CR) gets a ' so no formula runs.
    static func csvField(_ s: String) -> String {
        var v = s
        if let f = v.first, "=+-@\t\r".contains(f) { v = "'" + v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func csv(_ text: String) -> String {
        var out = "at,event,result,platform,name,by,detail\n"
        for r in rows(text) {
            out += [r.at, r.event, r.result, r.platform, r.name, r.by, r.detail].map(csvField).joined(separator: ",") + "\n"
        }
        return out
    }

    /// What travels with an export (IDEEN-74 266): which phone (its hash, never its name), which app version, which span,
    /// where the chain starts and ends and whether it held. A separate JSON document, so the exported lines stay exactly
    /// as written and their chain still verifies.
    struct Manifest: Equatable {
        var device: String
        var appVersion: String
        var from: String?, to: String?
        var lines: Int
        var firstHash: String?, lastHash: String?
        var firstSeq: Int?, lastSeq: Int?
        var chainOK: Bool
    }

    static func manifest(_ text: String, device: String, appVersion: String) -> Manifest {
        let ls = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let at = rows(text).map(\.at).filter { !$0.isEmpty }
        return Manifest(device: String(device.prefix(32)), appVersion: String(appVersion.prefix(32)), from: at.min(), to: at.max(),
                        lines: ls.count, firstHash: ls.first.map(hash(ofLine:)), lastHash: ls.last.map(hash(ofLine:)),
                        firstSeq: seq(of: ls.first), lastSeq: seq(of: ls.last), chainOK: verify(text).ok)
    }

    static func manifestJSON(_ m: Manifest, exportedAt: Date) -> String {
        func v(_ x: Any?) -> Any { x ?? NSNull() }
        let o: [String: Any] = ["kind": "deploy-center-audit-export", "version": 1, "exportedAt": stamp(exportedAt), "source": source,
                                "device": m.device, "appVersion": m.appVersion, "from": v(m.from), "to": v(m.to), "lines": m.lines,
                                "firstHash": v(m.firstHash), "lastHash": v(m.lastHash), "firstSeq": v(m.firstSeq), "lastSeq": v(m.lastSeq),
                                "chainOK": m.chainOK]
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(data: d, encoding: .utf8) ?? "{}"
    }

    /// Only the lines of one account, for its customer (1454): a line without that label is left out, so nothing of
    /// another account goes along. Lines keep their text (and so their hashes; the first one is not checked anyway).
    static func only(account: String, in text: String) -> String {
        let want = account.trimmingCharacters(in: .whitespaces)
        guard !want.isEmpty else { return "" }
        let keep = text.split(separator: "\n").filter { l in
            ((try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any])?["account"] as? String == want
        }
        return keep.isEmpty ? "" : keep.joined(separator: "\n") + "\n"
    }

    /// The entry that answers an unclear start once the host says what happened (1481): same attempt, the outcome.
    static func clarifying(_ unclear: Entry, outcome: String, at: Date) -> Entry {
        var e = unclear
        e.at = at; e.event = .clarified; e.detail = "outcome: \(outcome)"
        return e
    }

    /// The entry written when an account's label changes (1457): old and new label in the detail.
    static func relabeled(from old: String, to new: String, at: Date, platform: String) -> Entry {
        Entry(at: at, event: .accountRelabeled, platform: platform, name: "",
              detail: "account label: \(old) → \(new)", account: new)
    }

    /// The sentence for the screen: how the chain stands.
    static func summary(_ c: Check) -> String {
        if c.lines == 0 { return L("No entries yet.", "Noch keine Einträge.") }
        let back = c.backwards.map(String.init).joined(separator: ", ")
        let gaps = c.seqGaps.map(String.init).joined(separator: ", ")
        let count = c.seqGaps.isEmpty ? "" : " " + L("The count jumps at line \(gaps): a line before it is missing or out of order.",
                                                     "In Zeile \(gaps) springt die Zählung: Eine Zeile davor fehlt oder steht an falscher Stelle.")
        let clock = c.backwards.isEmpty ? "" : " " + L("The time goes back at line \(back): the phone's clock was set back, so those times are not certain.",
                                                       "In Zeile \(back) geht die Zeit zurück: Die Uhr des Handys wurde zurückgestellt, diese Zeiten sind nicht sicher.")
        if c.ok {
            return L("\(c.lines) entries, \(c.linked) linked to the one before. No broken link.",
                     "\(c.lines) Einträge, \(c.linked) mit dem vorigen verkettet. Keine Lücke.") + count + clock
        }
        let at = c.broken.map(String.init).joined(separator: ", ")
        let open = c.broken.filter { !c.noted.contains($0) }
        let where_ = c.restarts.map(String.init).joined(separator: ", "), rest = open.map(String.init).joined(separator: ", ")
        let noted: String
        if c.restarts.isEmpty { noted = "" }
        else if open.isEmpty {
            noted = " " + L("The app noticed it and noted it at line \(where_); the lines after it link on.",
                            "Die App hat es bemerkt und in Zeile \(where_) vermerkt; die Zeilen danach sind weiter verkettet.")
        } else {
            noted = " " + L("The app noted a break at line \(where_). Not noted by the app: line \(rest).",
                            "Die App hat einen Bruch in Zeile \(where_) vermerkt. Nicht von der App vermerkt: Zeile \(rest).")
        }
        return L("The link before line \(at) does not match: an entry there was changed or removed.",
                 "Die Verkettung vor Zeile \(at) stimmt nicht: Dort wurde ein Eintrag geändert oder entfernt.") + noted
    }
}
