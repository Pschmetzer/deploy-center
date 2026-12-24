// Deploy Center — what the nightly check and the auto-deploy guard found while nobody looked: one Mac notification each,
// once. New leaks or findings of the nightly check, a guard action that failed, an allowance that ends in 10 minutes.
// The decisions are pure (tested); the loop reads `deploys nightly status` and `deploys guard status` every 10 minutes
// (PollPace) and only when the person switched the matching feature on.

import Foundation

enum StatusAlerts {
    /// The switch of these notifications (on by default, as before it existed).
    static let enabledKey = "statusAlerts"
    typealias Note = (id: String, title: String, body: String)

    /// New leaks (louder) and new findings per repo, once per run (`repo@time`). Nothing for the first baseline run.
    static func nightly(_ r: NightlyReport, seen: Set<String>) -> [Note] {
        var out: [Note] = []
        for repo in r.repos {
            let stamp = "\(repo.repo)@\(Int(repo.at ?? 0))"
            guard repo.code != "baseline", repo.code != "refused" else { continue }
            if repo.newLeaks > 0, !seen.contains("nightly-leak:" + stamp) {
                out.append(("nightly-leak:" + stamp,
                            L("New secret leak in \(repo.repo)", "Neues Secret-Leak in \(repo.repo)"),
                            L("\(repo.newLeaks) new leak(s) in the nightly check. Open \(SettingsTab.claude.path) → Nightly check.",
                              "\(repo.newLeaks) neue(s) Leak(s) in der nächtlichen Prüfung. \(SettingsTab.claude.path) → Nächtliche Prüfung öffnen.")))
            }
            if repo.newFindings > 0, !seen.contains("nightly-find:" + stamp) {
                out.append(("nightly-find:" + stamp,
                            L("New findings in \(repo.repo)", "Neue Funde in \(repo.repo)"),
                            L("\(repo.newFindings) new finding(s) in the nightly check.", "\(repo.newFindings) neue(r) Fund(e) in der nächtlichen Prüfung.")))
            }
        }
        return out
    }

    /// A guard action that failed (`failed` or `error`), once per action.
    static func guardFailures(_ s: GuardStatus, seen: Set<String>) -> [Note] {
        s.lastActions.filter { $0.action == "failed" || $0.action == "error" }.compactMap { a in
            let id = "guard-fail:" + a.id
            guard !seen.contains(id) else { return nil }
            let name = a.project ?? a.platform
            return (id, L("Auto-deploy guard failed on \(name)", "Auto-Deploy-Wächter ist bei \(name) fehlgeschlagen"),
                    a.error.map { Tool.shorten(LogTools.maskSecrets($0), max: 160) } ?? "")
        }
    }

    /// An allowance that ends within 10 minutes (and has not ended), once per allowance and end time.
    static func expiring(_ s: GuardStatus, seen: Set<String>, now: Date = Date(), within: TimeInterval = 600) -> [Note] {
        s.allowances.compactMap { a in
            let left = a.expiresAt - now.timeIntervalSince1970
            let id = "guard-expiry:\(a.id)@\(Int(a.expiresAt))"
            guard left > 0, left <= within, !seen.contains(id) else { return nil }
            let scope = a.project == "*" ? a.platform : "\(a.platform)/\(a.project)"
            let mins = max(1, Int((left / 60).rounded(.up)))
            return (id, L("Auto-deploy allowance for \(scope) ends in \(mins) min", "Auto-Deploy-Erlaubnis für \(scope) endet in \(mins) Min."),
                    L("After that, pushes wait for a click again.", "Danach warten Pushes wieder auf einen Klick."))
        }
    }

    /// The memory of what was told, oldest first, newest 300 kept.
    static func remember(_ old: [String], _ new: [String], cap: Int = 300) -> [String] {
        var out = old
        for id in new where !out.contains(id) { out.append(id) }
        return Array(out.suffix(cap))
    }
}

@MainActor final class StatusAlertsWatch {
    static let shared = StatusAlertsWatch()
    private var timer: Timer?
    private var last: Date?
    private let key = "statusAlertsSeen"

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in
            Task { @MainActor in
                let w = StatusAlertsWatch.shared
                guard !PollPace.screensAsleep, PollPace.due(last: w.last, every: 600, factor: PollPace.now) else { return }
                await w.poll()
            }
        }
        timer?.tolerance = 12
        Task { try? await Task.sleep(for: .seconds(30)); await poll() }
    }

    func poll() async {
        last = Date()
        let d = UserDefaults.standard
        // Settings > Deploy & guard > Background jobs: off, neither the guard nor the nightly check is asked.
        guard d.object(forKey: StatusAlerts.enabledKey) as? Bool ?? true else { return }
        let first = d.object(forKey: key) == nil
        let old = d.stringArray(forKey: key) ?? []
        let seen = Set(old)
        var news: [StatusAlerts.Note] = []
        if let g = try? await Tool.json(["guard", "status", "--json"], as: GuardStatus.self, timeout: 20, background: true), g.enabled || !g.allowances.isEmpty {
            news += StatusAlerts.guardFailures(g, seen: seen) + StatusAlerts.expiring(g, seen: seen)
        }
        if let n = try? await Tool.json(["nightly", "status"], as: NightlyReport.self, timeout: 20, background: true), n.scheduled || n.lastRun != nil {
            news += StatusAlerts.nightly(n, seen: seen)
        }
        guard !news.isEmpty || first else { return }
        // The first answer after a start only fills the memory, like the PR watch; expiring allowances are always news.
        let loud = first ? news.filter { $0.id.hasPrefix("guard-expiry:") } : news
        let loudIds = Set(loud.map(\.id))
        d.set(StatusAlerts.remember(old, news.map(\.id).filter { !loudIds.contains($0) }), forKey: key)
        // Remembered only once delivered: what quiet hours or a Focus hold back comes with a later check.
        let stored = key
        for n in loud {
            Notify.remind(n.title, n.body, id: "status-" + n.id) { sent in
                if sent { d.set(StatusAlerts.remember(d.stringArray(forKey: stored) ?? [], [n.id]), forKey: stored) }
            }
        }
    }
}
