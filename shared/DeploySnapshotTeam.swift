// Deploy Center — The team block of the snapshot (version 2) and what widgets may show. Foundation only: the Mac app,
// the widgets and the iPhone app compile it.
//
// The team block is optional, and a reader of version 1 skips it, so old widgets keep working. It carries its own time
// (`at`): rules the Mac read more than an hour ago are not used for a decision on the phone (`fresh`); the phone reads the
// team file itself then, or says no. The phone's own reading is the main way; the Mac's block only fills in.
//
// The widget policy says what a widget may show: names, commit messages, costs. `forWidgets` applies it; on the lock
// screen only numbers are shown (`lockScreen`). A snapshot is kept under `writeMaxBytes` by dropping project rows, never
// the team block (`capped`).

import Foundation

extension DeploySnapshot {
    /// iPhone: the certificate that runs out next, as the Mac saw it at `at`.
    struct TLSNote: Codable, Equatable {
        var days: Int
        var host: String?
        var at: Date
        /// The days left at <date>, counted on from when the Mac looked.
        func left(at date: Date) -> Int { days - max(0, Int(date.timeIntervalSince(at) / 86400)) }
    }

    struct Team: Codable, Equatable {
        /// When the Mac read the rules.
        var at: Date
        /// viewer, deployer or admin, as the MDM or the team file says; nil: not set.
        var role: String? = nil
        /// A freeze in force now: until when and why.
        var freezeUntil: String? = nil
        var freezeReason: String? = nil
        /// Whether the shared window is open now, and how it reads ("mon–thu 09:00–16:00 Europe/Berlin").
        var windowOpen: Bool? = nil
        var window: String? = nil
        /// Who is on call (a login or a name the team chose), and until when.
        var onCall: String? = nil
        var onCallUntil: Date? = nil
        var budgets: [Budget]? = nil
        /// Per project key: the approvals a waiting deploy has and needs, and the pull request to approve.
        var approvals: [String: Approvals]? = nil
        /// Per project key: the owner and the cost centre (deploys owners, cost-centers).
        var owners: [String: Owner]? = nil
        /// Saved and spent this month, in US dollars (estimates).
        var savedMonth: Double? = nil
        var spentMonth: Double? = nil
        /// The repo hygiene score, 0–100 (deploys org-hygiene).
        var hygiene: Int? = nil

        struct Budget: Codable, Equatable {
            var name: String
            var spent: Double
            var limit: Double
            var share: Double { limit > 0 ? spent / limit : 0 }
        }
        struct Approvals: Codable, Equatable {
            var have: Int
            var need: Int
            var pr: Int? = nil
        }
        struct Owner: Codable, Equatable {
            var owner: String? = nil
            var costCenter: String? = nil
        }

        /// Rules younger than this count for a decision on the phone (ios/App/Policy.swift, teamMaxAge).
        static let maxAge: TimeInterval = 3600
        func fresh(at now: Date) -> Bool { now.timeIntervalSince(at) <= Self.maxAge && at <= now.addingTimeInterval(300) }
    }

    /// What widgets may show. Each flag only hides; nil and false show.
    struct WidgetPolicy: Codable, Equatable {
        var hideNames: Bool? = nil
        var hideCommits: Bool? = nil
        var hideCosts: Bool? = nil
        /// Set by an MDM: widgets say "Managed" quietly.
        var managed: Bool? = nil
        var redacted: Bool { hideNames == true || hideCommits == true || hideCosts == true }
    }

    /// The copy a widget shows under <policy>: names become "Project 1" …, messages and costs go. The counts stay.
    func forWidgets(_ policy: WidgetPolicy?) -> DeploySnapshot {
        guard let p = policy ?? widgetPolicy else { return self }
        var s = self
        if p.hideNames == true {
            s.projects = projects.enumerated().map { i, r in
                Project(name: Self.localized(language, "Project \(i + 1)", "Projekt \(i + 1)"), platform: r.platform, status: r.status,
                        commits: r.commits, prs: r.prs, since: r.since, message: nil, key: r.key, autofix: r.autofix, account: nil, hasDomain: r.hasDomain)
            }
            s.tls?.host = nil
            s.catalog = nil
            s.team?.owners = nil
            s.team?.onCall = nil
            s.team?.approvals = nil
        }
        if p.hideCommits == true {
            s.projects = s.projects.map { r in
                Project(name: r.name, platform: r.platform, status: r.status, commits: r.commits, prs: r.prs, since: r.since, message: nil,
                        key: r.key, autofix: r.autofix, account: r.account, hasDomain: r.hasDomain)
            }
        }
        if p.hideCosts == true {
            s = s.withoutCosts()
        }
        return s
    }

    /// `saving` is a constant of the snapshot: it goes by a trip through JSON, as a reader would see the file without it.
    private func withoutCosts() -> DeploySnapshot {
        var t = self
        t.team?.budgets = nil; t.team?.savedMonth = nil; t.team?.spentMonth = nil
        guard saving != nil, let d = try? Self.encoder.encode(t), var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return t }
        o.removeValue(forKey: "saving")
        guard let back = try? JSONSerialization.data(withJSONObject: o), let s = try? Self.decoder.decode(DeploySnapshot.self, from: back) else { return t }
        return s
    }

    /// The lock screen and StandBy at night: numbers only (no names, no messages, no costs), whatever the policy says.
    func lockScreen() -> DeploySnapshot {
        forWidgets(WidgetPolicy(hideNames: true, hideCommits: true, hideCosts: true, managed: widgetPolicy?.managed))
    }

    /// The largest snapshot written to the App Group (widgets read it often; iOS keeps an extension's memory small).
    static let writeMaxBytes = 64 * 1024

    /// The snapshot cut to <maxBytes> (writeMaxBytes; DeploySnapshot.maxBytes is the larger limit a widget still reads): project rows go from the end (the least urgent) down to ten, then the
    /// catalog (the "Project state" picker), then more rows; the team block and the counts stay. Nil when even that does not fit.
    func capped(maxBytes: Int = DeploySnapshot.writeMaxBytes) -> DeploySnapshot? {
        func size(_ s: DeploySnapshot) -> Int { (try? Self.encoder.encode(s).count) ?? Int.max }
        var s = self
        func cutRows(downTo rows: Int) {
            var n = size(s)
            while n > maxBytes, s.projects.count > rows {
                // Several at once (a row is under 1 KB): a list of thousands is not encoded once per row, on the main thread.
                s.projects.removeLast(max(1, min((n - maxBytes) / 1024, s.projects.count - rows)))
                n = size(s)
            }
        }
        cutRows(downTo: 10)
        // Without the catalog there is room again: cut from the whole list, not from the ten.
        if size(s) > maxBytes { s.catalog = nil; s.projects = projects; cutRows(downTo: 0) }
        return size(s) <= maxBytes ? s : nil
    }
}
