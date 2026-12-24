// Deploy Center for iPhone — Notifications in a company (IDEEN-74 V): one place for the preview policy (none, counts,
// full: the stricter of the person's and the MDM's choice), categories that can each be turned off, a daily digest
// instead of single notes, the hand-over at the end of an on-call shift, a note when the managed configuration changes
// (once), silence for an ended client account, and a badge that counts only one's own projects. Pure logic: what to say
// and when, never a name where the policy says counts.

import Foundation

enum NoteEnterprise {
    // MARK: Preview policy (1245, 1246)

    enum Kind: String { case failed, live, waiting, approval }

    /// Title and body of a deploy note under <mode> ("none", "counts", "full"). counts: how many, never a name;
    /// none: that something happened, nothing more.
    static func text(_ kind: Kind, count: Int, project: String?, mode: String) -> (title: String, body: String) {
        switch mode {
        case "full" where project != nil:
            let p = project!
            switch kind {
            case .failed: return (L("Deploy failed", "Deploy fehlgeschlagen"), L("\(p) did not go live.", "\(p) ging nicht live."))
            case .live: return (L("Live", "Live"), L("\(p) is live.", "\(p) ist live."))
            case .waiting: return (L("Waiting", "Wartet"), L("\(p) has changes waiting.", "\(p) hat wartende Änderungen."))
            case .approval: return (L("Approval asked", "Freigabe erbeten"), L("\(p) waits for your approval.", "\(p) wartet auf deine Freigabe."))
            }
        case "none":
            return (L("Deploy Center", "Deploy Center"), L("Something changed. Open the app to see it.", "Etwas hat sich geändert. In der App ansehen."))
        default:
            switch kind {
            case .failed: return (L("Deploy failed", "Deploy fehlgeschlagen"), count == 1 ? L("1 failure", "1 Fehler") : L("\(count) failures", "\(count) Fehler"))
            case .live: return (L("Live", "Live"), count == 1 ? L("1 deploy is live", "1 Deploy ist live") : L("\(count) deploys are live", "\(count) Deploys sind live"))
            case .waiting: return (L("Waiting", "Wartet"), count == 1 ? L("1 project waits", "1 Projekt wartet") : L("\(count) projects wait", "\(count) Projekte warten"))
            case .approval: return (L("Approval asked", "Freigabe erbeten"), count == 1 ? L("1 deploy waits for approval", "1 Deploy wartet auf Freigabe") : L("\(count) deploys wait for approval", "\(count) Deploys warten auf Freigabe"))
            }
        }
    }

    /// The text under the person's choice and the MDM's (the stricter wins: ManagedConfig.preview).
    static func text(_ kind: Kind, count: Int, project: String?, user: String, managed: ManagedConfig) -> (title: String, body: String) {
        text(kind, count: count, project: project, mode: managed.preview(user: user))
    }

    /// What Notes.post shows instead of its own words under <mode>: nil under "full". Under "counts" the kind of the
    /// note's id ("failed:…") says how many of what; a note of no such kind, and every note under "none", says only
    /// that something happened.
    static func masked(id: String?, mode: String) -> (title: String, body: String)? {
        guard mode != "full" else { return nil }
        let kind: Kind?
        switch (id ?? "").split(separator: ":").first.map(String.init) {
        case "failed", "reminder": kind = .failed
        case "live", "recovered": kind = .live
        case "waiting", "stale": kind = .waiting
        default: kind = nil
        }
        return text(kind ?? .failed, count: 1, project: nil, mode: kind == nil ? "none" : mode)
    }

    /// The morning and evening summary carry numbers only: "counts" keeps them, "none" does not.
    static func summary(_ text: String, mode: String) -> String { mode == "none" ? masked(id: nil, mode: mode)?.body ?? text : text }

    // MARK: Categories (1247, 1260)

    enum Category: String, CaseIterable {
        case approval, policy, key, budget, freeze
        var label: String {
            switch self {
            case .approval: return L("Approvals", "Freigaben")
            case .policy: return L("Policy", "Regeln")
            case .key: return L("Keys", "Schlüssel")
            case .budget: return L("Budgets", "Budgets")
            case .freeze: return L("Freezes", "Freezes")
            }
        }
    }

    static let offKey = "enterpriseNotesOff"

    /// Whether notes of <c> are wanted; each category can be turned off on its own.
    static func wanted(_ c: Category, off: Set<String>) -> Bool { !off.contains(c.rawValue) }

    // MARK: Daily digest (1249, 1250)

    struct Item: Equatable {
        var category: Category
        var at: Date
        var line: String
    }

    struct Digest: Equatable {
        var day: String          // YYYY-MM-DD in the calendar's zone
        var category: Category
        var count: Int
        var lines: [String]
    }

    /// The items grouped by day and category, oldest day first, categories in their order; at most 5 lines each.
    static func bundle(_ items: [Item], calendar: Calendar = .current) -> [Digest] {
        var groups: [String: [Category: [Item]]] = [:]
        for i in items {
            let c = calendar.dateComponents([.year, .month, .day], from: i.at)
            let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            groups[day, default: [:]][i.category, default: []].append(i)
        }
        var out: [Digest] = []
        for day in groups.keys.sorted() {
            for cat in Category.allCases {
                guard let list = groups[day]?[cat], !list.isEmpty else { continue }
                let sorted = list.sorted { $0.at < $1.at }
                out.append(Digest(day: day, category: cat, count: sorted.count, lines: sorted.prefix(5).map(\.line)))
            }
        }
        return out
    }

    /// What to send now and what to keep for the digest: with <daily> on, admin notes wait for the digest at <hour>;
    /// approvals are never held (someone waits for them). Turned-off categories go nowhere.
    static func route(_ items: [Item], daily: Bool, off: Set<String>) -> (now: [Item], digest: [Item]) {
        let kept = items.filter { Self.wanted($0.category, off: off) }
        guard daily else { return (kept, []) }
        return (kept.filter { $0.category == .approval }, kept.filter { $0.category != .approval })
    }

    /// The digest's text: one line per category.
    static func digestText(_ ds: [Digest]) -> String {
        ds.map { "\($0.category.label): \($0.count)" + ($0.lines.isEmpty ? "" : " – " + $0.lines.joined(separator: "; ")) }.joined(separator: "\n")
    }

    /// When the next digest goes out: the next <hour>:00 after <now>.
    static func nextDigest(after now: Date, hour: Int = 9, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, second: 0), matchingPolicy: .nextTime)
    }

    // MARK: On call (1252)

    /// The note at the end of one's own on-call shift when incidents are still open: hand them over. Nil otherwise.
    static func handover(shiftEnd: Date, openIncidents: Int, now: Date) -> (title: String, body: String)? {
        guard openIncidents > 0, now >= shiftEnd.addingTimeInterval(-15 * 60), now < shiftEnd.addingTimeInterval(60 * 60) else { return nil }
        return (L("On call ends", "Bereitschaft endet"),
                openIncidents == 1 ? L("1 incident is open: hand it over.", "1 Vorfall ist offen: übergeben.")
                                   : L("\(openIncidents) incidents are open: hand them over.", "\(openIncidents) Vorfälle sind offen: übergeben."))
    }

    // MARK: Managed configuration changed (1255)

    /// A short fingerprint of the managed configuration: what it allows, never its texts (no names in UserDefaults).
    static func fingerprint(_ m: ManagedConfig) -> String {
        let parts: [String] = [
            m.role?.rawValue ?? "-", "\(m.requireAppLock.map { $0 ? 1 : 0 } ?? -1)", "\(m.maxLockGraceMinutes ?? -1)",
            "\(m.allowDeployFromPhone.map { $0 ? 1 : 0 } ?? -1)", "\(m.allowRollbackFromPhone.map { $0 ? 1 : 0 } ?? -1)",
            (m.blockedProjects ?? []).sorted().joined(separator: ","), (m.allowedProviders ?? []).sorted().joined(separator: ","),
            "\(m.maxBulkDeploy ?? -1)", m.notificationPreview ?? "-", "\(m.hideProjectNames.map { $0 ? 1 : 0 } ?? -1)",
        ]
        return String(SHA256.hex(parts.joined(separator: "|")).prefix(16))
    }

    /// The note when the policy changed since the fingerprint seen last (nil: the first time, or nothing changed).
    static func policyChanged(last: String?, now m: ManagedConfig) -> (title: String, body: String)? {
        guard let last, last != fingerprint(m) else { return nil }
        let org = m.organizationName ?? L("Your organization", "Deine Organisation")
        return (L("Policy changed", "Regeln geändert"), L("\(org) changed what this app may do. See Settings.", "\(org) hat geändert, was diese App darf. Siehe Einstellungen."))
    }

    // MARK: Ended client accounts (1256)

    /// A note of a project in an account the agency marked as ended stays silent.
    static func silenced(account: String?, ended: Set<String>) -> Bool { account.map { ended.contains($0) } ?? false }

    // MARK: Badge (1257, 1258)

    struct Row: Equatable {
        var key: String
        var owner: String?
        var failed: Bool
        var waiting: Bool
    }

    /// The badge: failed (and, with <waiting>, waiting) projects; with <ownOnly> only those whose owner is <me>
    /// (any case). Without a known login, ownOnly counts all: a badge of 0 would hide failures.
    static func badge(_ rows: [Row], me: String?, ownOnly: Bool, waiting: Bool = false) -> Int {
        rows.filter { r in
            guard r.failed || (waiting && r.waiting) else { return false }
            guard ownOnly, let me, !me.isEmpty else { return true }
            return r.owner?.lowercased() == me.lowercased()
        }.count
    }
}
