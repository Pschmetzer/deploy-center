// Deploy Center for iPhone — the hosts' own audit events, read and sorted (ideas 74 items 292, 295–299): Vercel's
// team events (`/v1/events`) as a short line each, which of them touch security (a member, a role, a token, an
// environment variable, a domain), which are new since the last look, and the opt-in notification for them: an
// environment variable of production by its name (never its value), a domain added or removed, a new member (to admins
// only). Pure (Foundation only, tested by ios/Tests/provider-audit-tests.swift): the caller reads the events; nothing
// here asks a host. Texts from the host pass through LogMask, and a value is never read.

import Foundation

enum ProviderAudit {
    enum Kind: String, CaseIterable { case member, role, token, envVar, domain, deployment, project, other }

    struct Event: Equatable {
        var id: String
        var type: String
        var text: String
        var at: Date?
        var actor: String?
        /// Of an environment variable: its name and targets (production, preview …); its value is never read.
        var envName: String? = nil
        var targets: [String] = []
        /// Of a domain or a member: the domain or the login.
        var subject: String? = nil
    }

    /// The kind of an event, from its type and, when the type says little, its text (Vercel's types are words joined by
    /// "-", e.g. "team-member-join", "env-variable-add", "domain-delete").
    static func kind(type: String, text: String = "") -> Kind {
        let t = type.lowercased(), x = (type + " " + text).lowercased()
        func has(_ w: [String], _ s: String) -> Bool { w.contains { s.contains($0) } }
        if has(["role"], t) || has([" role ", "role to", "changed the role"], x) { return .role }
        if has(["member", "invite", "join", "leave"], t) { return .member }
        if has(["token", "access-group", "saml", "sso"], t) { return .token }
        if has(["env", "secret", "shared-env"], t) { return .envVar }
        if has(["domain", "alias", "dns", "cert"], t) { return .domain }
        if has(["deploy", "promote", "rollback"], t) { return .deployment }
        if has(["project"], t) { return .project }
        if has(["member", "invited"], x) { return .member }
        if has(["environment variable"], x) { return .envVar }
        if has(["domain"], x) { return .domain }
        return .other
    }

    /// Item 295: what touches who may do what or where traffic goes.
    static func securityRelevant(_ e: Event) -> Bool {
        [.member, .role, .token, .envVar, .domain].contains(kind(type: e.type, text: e.text))
    }

    /// The events of Vercel's `/v1/events` answer: `{"events": [{id, type, text, createdAt (ms), user: {username},
    /// payload: {key|name, target, domain, …}}]}`. An event without an id is left out; `payload.value` is never read.
    static func vercel(_ data: Data) -> [Event] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["events"] as? [[String: Any]] else { return [] }
        return list.compactMap { e in
            guard let id = e["id"] as? String, !id.isEmpty else { return nil }
            let p = e["payload"] as? [String: Any] ?? [:]
            let at = (e["createdAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            let targets: [String] = (p["target"] as? [String]) ?? ((p["target"] as? String).map { [$0] } ?? [])
            let name = (p["key"] as? String) ?? (p["name"] as? String)
            let subject = (p["domain"] as? String) ?? (p["username"] as? String) ?? ((p["user"] as? [String: Any])?["username"] as? String)
            return Event(id: id, type: e["type"] as? String ?? "", text: e["text"] as? String ?? "", at: at,
                         actor: (e["user"] as? [String: Any])?["username"] as? String,
                         envName: name.flatMap(envName), targets: targets.map { $0.lowercased() }, subject: subject)
        }
    }

    /// An environment variable's name as it may be shown: letters, digits and _ only, at most 64; else nil.
    static func envName(_ s: String) -> String? {
        let ok = !s.isEmpty && s.count <= 64 && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" } && s.allSatisfy(\.isASCII)
        return ok ? s : nil
    }

    /// Item 292: one short line: who, what (the host's own text, masked), and the kind.
    static func line(_ e: Event) -> String {
        let text = LogMask.mask(e.text.replacingOccurrences(of: "\n", with: " ")).map { $0.count > 160 ? String($0.prefix(160)) + "…" : $0 }
            ?? L("(text not shown)", "(Text nicht gezeigt)")
        let who = e.actor.map { "\($0): " } ?? ""
        return "\(word(kind(type: e.type, text: e.text))) · \(who)\(text)"
    }

    static func word(_ k: Kind) -> String {
        switch k {
        case .member: return L("Member", "Mitglied")
        case .role: return L("Role", "Rolle")
        case .token: return L("Access", "Zugang")
        case .envVar: return L("Variable", "Variable")
        case .domain: return L("Domain", "Domain")
        case .deployment: return L("Deploy", "Deploy")
        case .project: return L("Project", "Projekt")
        case .other: return L("Other", "Sonstiges")
        }
    }

    /// Item 295: security first, then the newest; the rest after.
    static func sorted(_ events: [Event]) -> [Event] {
        events.sorted { a, b in
            let sa = securityRelevant(a), sb = securityRelevant(b)
            if sa != sb { return sa }
            return (a.at ?? .distantPast) > (b.at ?? .distantPast)
        }
    }

    /// Item 296: the security events newer than the last look (nil: the first look says nothing, it only sets the mark).
    static func fresh(_ events: [Event], seenUntil: Date?) -> [Event] {
        guard let mark = seenUntil else { return [] }
        return events.filter { securityRelevant($0) && ($0.at ?? .distantPast) > mark }
    }

    struct Note: Equatable { var title: String; var body: String }

    /// Items 296–299: the notification for one new event, or nil. optIn: the setting is on; admin: this phone's role
    /// may see changes of members. A variable is named, its value never; only production variables are said (297).
    static func note(_ e: Event, optIn: Bool, admin: Bool) -> Note? {
        guard optIn else { return nil }
        let who = e.actor.map { " (\($0))" } ?? ""
        switch kind(type: e.type, text: e.text) {
        case .envVar:
            guard e.targets.contains("production") else { return nil }
            let n = e.envName ?? L("a variable", "eine Variable")
            return Note(title: L("Production variable changed", "Produktions-Variable geändert"),
                        body: L("\(n) was changed\(who). Its value is not shown.", "\(n) wurde geändert\(who). Der Wert wird nicht gezeigt."))
        case .domain:
            let d = e.subject ?? L("A domain", "Eine Domain")
            let gone = e.type.lowercased().contains("delete") || e.type.lowercased().contains("remove")
            return Note(title: gone ? L("Domain removed", "Domain entfernt") : L("Domain changed", "Domain geändert"),
                        body: L("\(d)\(who). Check that it is yours.", "\(d)\(who). Prüfe, dass sie euch gehört."))
        case .member, .role:
            guard admin else { return nil }
            let m = e.subject ?? L("Someone", "Jemand"), what = word(kind(type: e.type, text: e.text))
            return Note(title: L("Team members changed", "Team-Mitglieder geändert"), body: "\(m): \(what)\(who).")
        case .token:
            return Note(title: L("Access changed", "Zugang geändert"), body: L("A token or sign-in setting changed\(who).", "Ein Token oder eine Anmeldeeinstellung wurde geändert\(who)."))
        default: return nil
        }
    }
}
