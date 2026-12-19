// Deploys outside the rule (ideas 74 item 304): production deploys of projects that need approvals with no approval near
// them in the team journal. The same rule as `deploys audit gaps` and `deploys compliance` (lib/x-audit.sh): an approval
// or a --force of the project from 15 minutes before the deploy to 5 minutes after it counts; a --force is listed apart,
// with its reason. Pure logic (Foundation only, tested by ios/Tests/approvals-tests.swift). It reads, it starts nothing.

import Foundation

enum ApprovalGaps {
    static let before: TimeInterval = 15 * 60
    static let after: TimeInterval = 5 * 60

    /// A deploy from the history or an audit log.
    struct Deploy: Equatable {
        var at: Date
        var project: String
        var by = ""
        var source = "iphone"
        /// Only production deploys that went live count: a preview, a failed or a cancelled one is left out.
        var production = true
        var failed = false
    }

    /// A line of the team journal: `approved` or `forced` for a project.
    struct Mark: Equatable {
        var at: Date
        var project: String
        var forced = false
        var by = ""
        var reason = ""
    }

    enum Kind: Equatable { case gap, forced(by: String, reason: String) }

    struct Row: Equatable {
        var deploy: Deploy
        var need: Int
        var kind: Kind
    }

    struct Report: Equatable {
        var checked = 0
        var rows: [Row] = []
        var gaps: Int { rows.filter { $0.kind == .gap }.count }
        var forced: Int { rows.count - gaps }
    }

    /// `need`: the approvals each project needs (deploy-center.json "approvals"); a project with 0 or none is not checked.
    static func report(deploys: [Deploy], marks: [Mark], need: [String: Int], from: Date? = nil, to: Date? = nil) -> Report {
        var r = Report()
        for d in deploys.sorted(by: { $0.at < $1.at }) {
            guard d.production, !d.failed, let n = need[d.project], n >= 1 else { continue }
            if let f = from, d.at < f { continue }
            if let t = to, d.at > t { continue }
            r.checked += 1
            let near = marks.filter { $0.project == d.project && $0.at >= d.at - before && $0.at <= d.at + after }
            if near.contains(where: { !$0.forced }) { continue }
            if let f = near.first(where: { $0.forced }) {
                r.rows.append(Row(deploy: d, need: n, kind: .forced(by: f.by, reason: f.reason)))
            } else {
                r.rows.append(Row(deploy: d, need: n, kind: .gap))
            }
        }
        return r
    }

    /// One line under the report's title.
    static func summary(_ r: Report) -> String {
        if r.checked == 0 { return L("No production deploy of a project that needs approvals.", "Kein Produktions-Deploy eines Projekts, das Freigaben braucht.") }
        if r.rows.isEmpty { return L("All \(r.checked) production deploys had an approval.", "Alle \(r.checked) Produktions-Deploys hatten eine Freigabe.") }
        return L("\(r.gaps) of \(r.checked) without an approval, \(r.forced) with --force.",
                 "\(r.gaps) von \(r.checked) ohne Freigabe, \(r.forced) mit --force.")
    }

    /// Why a gap can happen, for the footer of the report.
    static var hint: String {
        L("A deploy without an approval was started past Deploy Center: in the host dashboard, on another Mac or on a phone whose log is not imported.",
          "Ein Deploy ohne Freigabe wurde an Deploy Center vorbei gestartet: im Dashboard des Hosts, auf einem anderen Mac oder auf einem Telefon, dessen Protokoll nicht importiert ist.")
    }
}
