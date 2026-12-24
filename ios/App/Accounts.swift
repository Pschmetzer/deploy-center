// Deploy Center for iPhone — several accounts and teams (ideas 74 A): the list of accounts, its limits, the keychain name
// of each account's key, what removing an account deletes, what may leave the phone (labels, never keys) and the texts
// for the IT inventory and the "who am I where" page. Pure logic (Foundation only), so ios/Tests checks it anywhere.
// Nothing here reads a key's value or talks to a host.

import Foundation

struct Account: Codable, Equatable, Identifiable {
    /// "vercel", "render", "github"; "netlify" and "fly" are known names for later, read-only, with no host yet.
    var provider: String
    /// Stable and made here (a short random id), never the provider's team id: it names the key in the keychain.
    var id: String
    /// Free text such as "Client North"; shown in rows, notifications and the switcher.
    var label: String
    /// Vercel team id (team_…), Render owner id (tea-…/usr-…) or GitHub organization, when the account is one team.
    var team: String? = nil
    /// "#RRGGBB"; nil: no colour.
    var color: String? = nil
    /// Not read while paused; the key stays.
    var paused: Bool = false
    /// The client's contract ended (IDEEN-74 1143): never read again, its audit lines stay; Tenants.removal deletes the rest.
    var ended: Date? = nil
    /// Belongs to the company: never in an export or a shared text with its label.
    var company: Bool = false
    var lastUsed: Date? = nil
    /// Login and role as the provider last named them, for "who am I where" (never a key).
    var login: String? = nil
    var role: String? = nil
    /// When the key was saved, for its age in the inventory.
    var keySavedAt: Date? = nil
}

enum Accounts {
    static let maxCount = 20
    static let maxLabel = 40
    /// Providers whose keys the app uses today.
    static let live: Set<String> = ["vercel", "render", "github"]
    /// Names kept for later: an account of these is read-only and has no host (check-hosts.py allows none).
    static let later: Set<String> = ["netlify", "fly"]

    static func readOnly(_ a: Account) -> Bool { later.contains(a.provider) }

    // MARK: Limits (ideas A2, A50, A80)

    /// What is wrong with <list>, one text per problem; empty when it may be saved.
    static func problems(_ list: [Account]) -> [String] {
        var out: [String] = []
        if list.count > maxCount {
            out.append(L("At most \(maxCount) accounts; this list has \(list.count).", "Höchstens \(maxCount) Konten; diese Liste hat \(list.count)."))
        }
        var ids = Set<String>(), labels: [String: Int] = [:]
        for a in list {
            let t = a.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { out.append(L("An account of \(a.provider) has no label.", "Ein Konto von \(a.provider) hat kein Etikett.")) }
            if t.count > maxLabel { out.append(L("The label „\(t.prefix(20))…“ is longer than \(maxLabel) characters.", "Das Etikett „\(t.prefix(20))…“ ist länger als \(maxLabel) Zeichen.")) }
            if !live.contains(a.provider) && !later.contains(a.provider) { out.append(L("Unknown provider „\(a.provider)“.", "Unbekannter Anbieter „\(a.provider)“.")) }
            if !ids.insert(a.id).inserted || a.id.isEmpty { out.append(L("Two accounts share the id „\(a.id)“.", "Zwei Konten haben dieselbe Kennung „\(a.id)“.")) }
            if !t.isEmpty { labels[t.lowercased(), default: 0] += 1 }
        }
        for (l, n) in labels.sorted(by: { $0.key < $1.key }) where n > 1 {
            out.append(L("\(n) accounts are labelled „\(l)“: give each its own label.", "\(n) Konten heißen „\(l)“: jedem ein eigenes Etikett geben."))
        }
        return out
    }

    /// A new id: 8 lowercase letters and digits.
    static func newID(_ random: () -> UInt8 = { UInt8.random(in: 0...255) }) -> String {
        let abc = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<8).map { _ in abc[Int(random()) % abc.count] })
    }

    // MARK: The key of each account (ideas A3, A13)

    /// The keychain name of the account's key: "vercel.<id>". The one key of the first app was named "vercel".
    static func keyName(_ a: Account) -> String { a.provider + "." + a.id }

    /// Moves the key of the first app ("vercel", "render", "github") to the name of <account>, when that name has no key
    /// yet. The old entry is deleted only after the new one was written and reads back the same, so no key is lost.
    /// Returns what happened: "moved", "kept" (the new name already had a key), "none" (no old key) or "failed".
    @discardableResult
    static func migrateLegacyKey(to a: Account, backend: KeychainBackend, group: String?) -> String {
        let new = keyName(a)
        if backend.copy(new, group: group).data != nil { return "kept" }
        guard let old = backend.copy(a.provider, group: group).data else { return "none" }
        guard backend.write(new, old, group: group) == errSecSuccess, backend.copy(new, group: group).data == old else { return "failed" }
        _ = backend.delete(a.provider, group: group)
        return "moved"
    }

    /// What removing <account> deletes: its key, its "saved at" and "used" stamps, its cache, and the history entries of
    /// its projects (keys "<Provider>/<id>" in <projectKeys>). Nothing of another account, even of the same provider.
    static func removal(_ a: Account, projectKeys: Set<String>, historyKeys: [String]) -> (keys: [String], defaults: [String], history: [String]) {
        let k = keyName(a)
        return ([k], ["keySavedAt." + k, "accountUsed." + a.id, "accountCache." + a.id], historyKeys.filter { projectKeys.contains($0) })
    }

    // MARK: What may leave the phone (ideas A15, A49, A71, A77, A78)

    /// The labels for the settings file: provider, label, team and colour; never a key, never a company account.
    static func exportable(_ list: [Account]) -> [[String: String]] {
        list.filter { !$0.company }.map { a in
            var d = ["provider": a.provider, "label": a.label]
            if let t = a.team { d["team"] = t }
            if let c = a.color { d["color"] = c }
            return d
        }
    }

    /// Accounts from an imported settings file: new ids, paused (no key yet, nothing is read until one is typed),
    /// at most what still fits. Labels that are already there are left out.
    static func imported(_ rows: [[String: String]], into list: [Account], newID: () -> String = { newID() }) -> [Account] {
        var have = Set(list.map { $0.provider + "|" + $0.label.lowercased() }), out: [Account] = []
        for r in rows {
            guard let p = r["provider"], live.contains(p) || later.contains(p), let l = r["label"]?.trimmingCharacters(in: .whitespaces),
                  !l.isEmpty, l.count <= maxLabel, list.count + out.count < maxCount, have.insert(p + "|" + l.lowercased()).inserted else { continue }
            var a = Account(provider: p, id: newID(), label: l, team: r["team"], paused: true)
            if let c = r["color"], hex(c) != nil { a.color = c }
            out.append(a)
        }
        return out
    }

    /// The label as screenshots and the demo show it: "Account 2" instead of a client's name.
    static func shown(_ a: Account, in list: [Account], masked: Bool) -> String {
        guard masked else { return a.label }
        let n = (list.firstIndex(where: { $0.id == a.id }) ?? 0) + 1
        return L("Account \(n)", "Konto \(n)")
    }

    /// One line per account for the IT: provider, label (masked for company accounts when asked), role, key age.
    /// Never a key, never a login of another person.
    static func inventory(_ list: [Account], now: Date, masked: Bool = false) -> String {
        var lines = [L("Provider\tLabel\tRole\tKey age (days)\tState", "Anbieter\tEtikett\tRolle\tSchlüsselalter (Tage)\tZustand")]
        for a in list {
            let age = KeyHealth.ageDays(savedAt: a.keySavedAt, now: now).map(String.init) ?? "–"
            let state = a.ended != nil ? L("ended", "beendet") : a.paused ? L("paused", "pausiert") : readOnly(a) ? L("read-only", "nur lesen") : L("active", "aktiv")
            lines.append([a.provider, shown(a, in: list, masked: masked), a.role ?? "–", age, state].joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }

    /// "Who am I where", as text to share with an admin: login, team and role per account, never a key.
    static func whoAmI(_ list: [Account], masked: Bool = false) -> String {
        if list.isEmpty { return L("No accounts on this iPhone.", "Keine Konten auf diesem iPhone.") }
        return list.map { a in
            let who = a.login ?? L("login not known", "Login unbekannt")
            let team = a.team.map { masked ? L("team set", "Team gesetzt") : $0 } ?? L("personal", "persönlich")
            return "\(a.provider) · \(shown(a, in: list, masked: masked)): \(who) · \(team) · \(a.role ?? L("role not known", "Rolle unbekannt"))"
        }.joined(separator: "\n")
    }

    // MARK: Use and duplicates (ideas A16, A63, A64)

    /// Accounts whose keys answer as the same login on the same provider (and team): the second one reads twice.
    static func duplicates(_ list: [Account]) -> [[Account]] {
        let g = Dictionary(grouping: list.filter { $0.login != nil }) { $0.provider + "|" + ($0.login ?? "").lowercased() + "|" + ($0.team ?? "") }
        return g.values.filter { $0.count > 1 }.sorted { $0[0].label < $1[0].label }
    }

    static func lastUsedText(_ a: Account, now: Date) -> String {
        guard let d = a.lastUsed else { return L("never used", "nie benutzt") }
        let days = max(0, Int(now.timeIntervalSince(d) / 86_400))
        return days == 0 ? L("used today", "heute benutzt") : days == 1 ? L("used yesterday", "gestern benutzt") :L("used \(days) days ago", "vor \(days) Tagen benutzt")
    }

    static let staleDays = 60
    /// Accounts unused for 60 days or more (and not paused): offer to remove them, so no key lies around.
    static func stale(_ list: [Account], now: Date) -> [Account] {
        list.filter { a in
            guard !a.paused, a.ended == nil, let d = a.lastUsed ?? a.keySavedAt else { return false }
            return now.timeIntervalSince(d) >= Double(staleDays) * 86_400
        }
    }

    static func staleNote(_ a: Account) -> String {
        L("„\(a.label)“ has not been used for \(staleDays) days. Remove the account and its key?",
          "„\(a.label)“ wurde seit \(staleDays) Tagen nicht benutzt. Konto und Schlüssel entfernen?")
    }

    // MARK: Where an account shows (ideas A26, A27, A28)

    /// The prefix of a notification: the label when there is more than one account.
    static func notePrefix(_ label: String?, accounts: Int) -> String {
        guard accounts > 1, let l = label, !l.isEmpty else { return "" }
        return l + ": "
    }

    /// The accounts a Focus shows: the ones it names, or all when it names none (an unknown id shows nothing of it).
    static func inFocus(_ list: [Account], focusIDs: [String]?) -> [Account] {
        guard let ids = focusIDs, !ids.isEmpty else { return list }
        let set = Set(ids)
        return list.filter { set.contains($0.id) }
    }

    /// Lines of the morning summary under the label of their account; lines of no account come last under "Other".
    static func grouped(_ lines: [(account: String?, line: String)], order: [Account]) -> String {
        var out: [String] = []
        for a in order {
            let mine = lines.filter { $0.account == a.id }.map(\.line)
            if !mine.isEmpty { out.append(a.label + ":\n" + mine.map { "• " + $0 }.joined(separator: "\n")) }
        }
        let rest = lines.filter { l in l.account == nil || !order.contains(where: { $0.id == l.account }) }.map(\.line)
        if !rest.isEmpty { out.append(L("Other", "Sonstige") + ":\n" + rest.map { "• " + $0 }.joined(separator: "\n")) }
        return out.joined(separator: "\n\n")
    }

    // MARK: Colour (idea A44)

    static func hex(_ s: String) -> Contrast.RGB? {
        let t = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        return Contrast.RGB(r: Double(v >> 16 & 255) / 255, g: Double(v >> 8 & 255) / 255, b: Double(v & 255) / 255)
    }

    /// Whether <color> stands out 3:1 (WCAG for large text and marks) on white and on black, so it works in light and dark mode.
    static func readable(_ color: String) -> Bool {
        guard let c = hex(color) else { return false }
        let white = Contrast.RGB(r: 1, g: 1, b: 1), black = Contrast.RGB(r: 0, g: 0, b: 0)
        return Contrast.ratio(c, white) >= 3 && Contrast.ratio(c, black) >= 3
    }

    /// Colours for labels that read in both modes.
    static let palette = ["#2F6FDB", "#C2410C", "#15803D", "#7C3AED", "#B45309", "#DB2777", "#0E7490", "#6B7280"]

    // MARK: Health and diagnosis (ideas A41, A59)

    /// One line per account for the admin view: key age, limit, last error.
    static func healthLine(_ a: Account, limit: KeyHealth.Limit?, lastError: String?, now: Date) -> String {
        var parts = [a.label]
        if let d = KeyHealth.ageDays(savedAt: a.keySavedAt, now: now) { parts.append(KeyHealth.ageText(days: d)) }
        if let l = limit { parts.append(KeyHealth.low(l) ? L("limit low", "Limit knapp") : L("limit ok", "Limit ok")) }
        if let e = lastError, !e.isEmpty { parts.append(String(e.prefix(60))) }
        if a.paused { parts.append(L("paused", "pausiert")) }
        return parts.joined(separator: " · ")
    }

    /// For the diagnosis: how many accounts of each provider, never a label or a team.
    static func diagnosis(_ list: [Account]) -> String {
        let n = Dictionary(grouping: list, by: \.provider).mapValues(\.count)
        guard !n.isEmpty else { return L("Accounts: none", "Konten: keine") }
        return L("Accounts: ", "Konten: ") + n.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }

    // MARK: Order of reads (idea A47)

    /// The order to read accounts in: the active one first, then by remaining limit (most first); paused ones and those
    /// with no remaining limit are left out. At most <parallel> per round.
    static func schedule(_ list: [Account], active: String?, remaining: [String: Int], parallel: Int) -> [[String]] {
        let ready = list.filter { Tenants.reads($0) && !readOnly($0) && (remaining[$0.id] ?? 1) > 0 }
        let sorted = ready.sorted { a, b in
            if (a.id == active) != (b.id == active) { return a.id == active }
            let ra = remaining[a.id] ?? Int.max, rb = remaining[b.id] ?? Int.max
            return ra != rb ? ra > rb : a.label < b.label
        }.map(\.id)
        let n = max(1, parallel)
        return stride(from: 0, to: sorted.count, by: n).map { Array(sorted[$0..<min($0 + n, sorted.count)]) }
    }
}
