// Deploy Center for iPhone — the change note to share before a deploy (IDEEN-74 L 926–930): what goes live (commits),
// its change class and risk, who approved it and the ticket, in the team's own format when deploy-center.json has a
// "changeNoteTemplate". Placeholders are plain words in braces ({project}, {sha}, …): they are replaced once, nothing is
// run or looked up, a value is never read for placeholders again, and an unknown placeholder stays as it is. Also the
// text for a status page about a deploy window ("maintenance 10:00–11:00"). Foundation only, tested in ios/Tests.

import Foundation

enum ChangeNote {
    /// The placeholders a template may use.
    static let keys = ["project", "sha", "commits", "count", "class", "risk", "approvers", "ticket", "when", "by"]

    /// <template> with every {key} of <values> replaced, left to right in one pass. "{{" and "}}" stay as written.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        var out = "", rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            let after = rest[rest.index(after: open)...]
            if let close = after.firstIndex(of: "}"), case let key = String(after[..<close]),
               key.range(of: #"^[a-z]{1,20}$"#, options: .regularExpression) != nil, let v = values[key] {
                out += v
                rest = after[after.index(after: close)...]
            } else {
                out += "{"
                rest = after
            }
        }
        return out + rest
    }

    struct Change: Equatable {
        var project: String
        var sha: String
        var commits: [String] = []
        var changeClass: String?          // "emergency", "normal" or "standard" (ChangeClass)
        var risk: String?
        var approvers: [String] = []
        var ticket: String?
        var when: String?
        var by: String?
    }

    static func values(_ c: Change) -> [String: String] {
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let list = c.commits.prefix(20).map { "- " + clean(String($0.prefix(200))) }
        let cls: String
        switch c.changeClass {
        case "emergency": cls = L("emergency", "Notfall")
        case "normal": cls = L("normal", "normal")
        case "standard": cls = L("standard", "Standard")
        default: cls = L("not known", "unbekannt")
        }
        return ["project": clean(c.project), "sha": String(c.sha.prefix(7)), "commits": list.joined(separator: "\n"),
                "count": String(c.commits.count), "class": cls, "risk": c.risk.map(clean) ?? L("not known", "unbekannt"),
                "approvers": c.approvers.isEmpty ? L("none", "keine") : c.approvers.map(clean).joined(separator: ", "),
                "ticket": c.ticket.map(clean) ?? L("none", "keins"), "when": c.when.map(clean) ?? L("now", "jetzt"),
                "by": c.by.map(clean) ?? ""]
    }

    static var defaultTemplate: String {
        L("Change: {project} at {sha} ({count} commits)\nClass: {class}, risk {risk}\nApproved by: {approvers}\nTicket: {ticket}\nWhen: {when}\n{commits}",
          "Change: {project} bei {sha} ({count} Commits)\nKlasse: {class}, Risiko {risk}\nFreigegeben von: {approvers}\nTicket: {ticket}\nWann: {when}\n{commits}")
    }

    /// The note for <c>, in the team's template (deploy-center.json "changeNoteTemplate", at most 4 KB) or the default.
    static func note(_ c: Change, template: String? = nil) -> String {
        let t = template.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.utf8.count > 4096 ? nil : $0 } ?? defaultTemplate
        return fill(t, values(c)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// For a status page: "Maintenance Tue 10:00–12:00 (Europe/Berlin): deploys may cause short interruptions."
    static func maintenance(_ w: TeamRules.Window, german: Bool? = nil) -> String {
        let days = (w.days ?? []).map { String($0.prefix(3)) }
        let en = ["mon": "Mon", "tue": "Tue", "wed": "Wed", "thu": "Thu", "fri": "Fri", "sat": "Sat", "sun": "Sun"]
        let de = ["mon": "Mo", "tue": "Di", "wed": "Mi", "thu": "Do", "fri": "Fr", "sat": "Sa", "sun": "So"]
        let span = "\(w.from ?? "00:00")–\(w.to ?? "24:00")" + (w.tz.map { " (\($0))" } ?? "")
        let dEn = days.isEmpty ? "Daily" : days.map { en[$0.lowercased()] ?? $0 }.joined(separator: ", ")
        let dDe = days.isEmpty ? "Täglich" : days.map { de[$0.lowercased()] ?? $0 }.joined(separator: ", ")
        let enText = "Maintenance \(dEn) \(span): deploys may cause short interruptions."
        let deText = "Wartung \(dDe) \(span): Deploys können kurz unterbrechen."
        if let german { return german ? deText : enText }
        return L(enText, deText)
    }
}
