// Approval figures (ideas 74 items 197, 198, 229): per project how long a commit waited for its approval, and how many
// approvals each person gave, numbered unless names are asked for. The same rule as `deploys audit approvals`
// (lib/x-audit.sh): the wait runs from the first "waiting for approval" of that project and commit to the approval; an
// approval nobody waited for has no wait. Pure logic (Foundation only, tested by ios/Tests/approvals-tests.swift).

import Foundation

enum ApprovalStats {
    /// A refusal for want of an approval, as the journal or the phone noted it.
    struct Asked: Equatable { var project: String; var sha: String; var at: Date }
    /// An approval that let a deploy go (the team journal's `approved`).
    struct Approved: Equatable { var project: String; var sha: String; var at: Date; var approvers: [String] }

    struct Row: Equatable { var approved: Approved; var waitMinutes: Int? }
    struct Project: Equatable { var project: String; var approvals: Int; var measured: Int; var medianWaitMinutes: Double?; var maxWaitMinutes: Int? }
    struct Person: Equatable { var name: String; var count: Int }
    struct Report: Equatable { var rows: [Row]; var projects: [Project]; var people: [Person] }

    /// A short SHA matches the long one it starts.
    static func same(_ short: String, _ long: String) -> Bool { !short.isEmpty && long.lowercased().hasPrefix(short.lowercased()) }

    static func median(_ v: [Int]) -> Double? {
        let s = v.sorted(); guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? Double(s[s.count / 2]) : Double(s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func report(asked: [Asked], approved: [Approved], from: Date, to: Date, names: Bool = false) -> Report {
        let rows = approved.filter { $0.at >= from && $0.at <= to }.sorted { $0.at < $1.at }.map { a -> Row in
            let first = asked.filter { $0.project == a.project && $0.at <= a.at && same($0.sha, a.sha) }.map(\.at).min()
            return Row(approved: a, waitMinutes: first.map { Int(a.at.timeIntervalSince($0) / 60) })
        }
        let projects = Dictionary(grouping: rows, by: { $0.approved.project }).keys.sorted().map { p -> Project in
            let r = rows.filter { $0.approved.project == p }, w = r.compactMap(\.waitMinutes)
            return Project(project: p, approvals: r.count, measured: w.count, medianWaitMinutes: median(w), maxWaitMinutes: w.max())
        }
        var counts: [String: Int] = [:]
        for r in rows { for u in r.approved.approvers { counts[u, default: 0] += 1 } }
        let sorted = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        let alias = Dictionary(uniqueKeysWithValues: sorted.enumerated().map {
            ($0.element.key, names ? $0.element.key : L("Approver \($0.offset + 1)", "Freigeber \($0.offset + 1)"))
        })
        let people = sorted.map { Person(name: alias[$0.key] ?? $0.key, count: $0.value) }
        // Without names the rows carry the numbers too, so a CSV of them names nobody.
        let shown = names ? rows : rows.map { r in
            var x = r; x.approved.approvers = r.approved.approvers.map { alias[$0] ?? $0 }; return x
        }
        return Report(rows: shown, projects: projects, people: people)
    }

    /// One line per project for Insights.
    static func line(_ p: Project) -> String {
        guard let m = p.medianWaitMinutes, let x = p.maxWaitMinutes else {
            return L("\(p.project): \(p.approvals) approved, no wait measured", "\(p.project): \(p.approvals) freigegeben, keine Wartezeit gemessen")
        }
        return L("\(p.project): \(p.approvals) approved, median wait \(Int(m)) min, longest \(x) min",
                 "\(p.project): \(p.approvals) freigegeben, Wartezeit im Median \(Int(m)) min, längste \(x) min")
    }

    /// Item 229: the approvals as CSV, with the columns of `deploys audit approvals --csv` (by is not known on the phone).
    static func csv(_ r: Report) -> String {
        var out = "at,project,sha,by,need,approvers,wait_minutes\n"
        for row in r.rows {
            let a = row.approved
            out += [AuditLog.stamp(a.at), a.project, String(a.sha.prefix(12)), "", "", a.approvers.joined(separator: " "),
                    row.waitMinutes.map(String.init) ?? ""].map(AuditLog.csvField).joined(separator: ",") + "\n"
        }
        return out
    }
}
