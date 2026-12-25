// Deploy Center — Two things the store takes from, or puts into, the history: where a rollback went back to, and the
// usual build time of a project this Mac has not timed itself yet.

import Foundation

extension Store {
    /// "Hotfix · back to dpl_x": the reason given (if any) and the deployment production went back to.
    nonisolated static func rollbackNote(_ why: String?, to target: String) -> String {
        let back = L("back to \(target)", "zurück auf \(target)")
        return why.map { $0 + " · " + back } ?? back
    }

    /// The deploy the person saw in the question, as the argument of `rollback`. Nothing shown: the script picks.
    nonisolated static func rollbackTarget(_ id: String?) -> [String] {
        guard let id, !id.isEmpty, !id.hasPrefix("-") else { return [] }
        return [id]
    }

    /// "Retry …" of a failure's notification repeats what failed, like the row's: a rollback goes to its own
    /// question, a preview stays a preview, a deploy keeps its commit and cache setting.
    func askRetry(_ i: Item) {
        switch failedAttempt(i) {
        case .rollback: pendingRollback = Self.key(i)
        case .deploy(let job) where job.preview: retry([job])
        case .deploy(let job): pendingRetryJob = job; pendingAskDeploy = i
        case nil: pendingAskDeploy = i
        }
    }
    /// The job `askRetry` wants repeated; taken once by the window.
    func takeRetryJob() -> Job? { defer { pendingRetryJob = nil }; return pendingRetryJob }

    /// The two ends where following gave up: the deploy may be live, so the row says "status unknown", not "failed".
    nonisolated static var unknownEndNotAvailable: String { L("Status not available – check the dashboard", "Status nicht abrufbar – im Dashboard nachsehen") }
    nonisolated static var unknownEndTooLong: String { L("No result after 12 hours – check the dashboard", "Kein Ergebnis nach 12 Stunden – im Dashboard nachsehen") }
    nonisolated static func isUnknownEnd(_ message: String) -> Bool { message == unknownEndNotAvailable || message == unknownEndTooLong }

    /// A new Mac or a new project row: the usual build time comes from the history, read off the main thread.
    func seedDurations(_ rows: [Item]) {
        guard rows.contains(where: { durations[Self.key($0)] == nil }) else { return }
        Task {
            let medians = await Task.detached(priority: .utility) { DeployETA.table().medians }.value
            let new = Self.seeds(rows, have: Set(durations.keys), medians: medians)
            if !new.isEmpty { durations.merge(new) { a, _ in a } }
        }
    }

    /// The durations to add, per row key: for rows without any, the median of the history (`DeployETA.medians`).
    nonisolated static func seeds(_ rows: [Item], have: Set<String>, medians: [String: Double]) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for i in rows where !have.contains(key(i)) {
            if let m = medians["\(i.platform.cli)/\(i.name)"] { out[key(i)] = [m] }
        }
        return out
    }
}
