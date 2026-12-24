// Deploy Center — One script process for the same read asked at the same time (Tool.run).

import Foundation

/// Callers that ask for the same list while it is being read wait for that one process instead of
/// starting their own. Only reads: a call that may change something is never shared, and after one
/// no older read is joined (its answer may be from before the change).
final class ToolShare: @unchecked Sendable {
    static let shared = ToolShare()

    /// The reads worth sharing, by their words without the flags.
    private static let reads: Set<String> = ["changed", "sessions", "desktop-sessions", "local-sessions", "control list", "config",
        "providers", "doctor", "prs", "speed status", "perf status", "perf docker", "autofix status", "vercel json", "render json", "repos stranded"]
    private static let flags: Set<String> = ["--json", "--cached", "--starred"]

    static func shareable(_ args: [String], stdin: String?) -> Bool {
        guard stdin == nil, args.contains("--json") || args.last == "json" else { return false }
        guard args.allSatisfy({ !$0.hasPrefix("-") || flags.contains($0) }) else { return false }
        return reads.contains(args.filter { !$0.hasPrefix("-") }.joined(separator: " "))
    }
    /// A call after which an older read may be out of date.
    static func changes(_ args: [String], stdin: String?) -> Bool {
        if stdin != nil || args.contains("--yes") { return true }
        if args.contains("--json") || args.last == "json" || args.contains("--version") { return false }
        // The follow-up polls (every 6 s) only read; they must not make the running reads outdated.
        return !(args.count == 2 && args[1] == "status" && ["vercel", "render"].contains(args[0]))
    }

    private struct Run {
        let task: Task<Void, Never>
        var waiting: [UUID: CheckedContinuation<Data, Error>]
    }
    private let lock = NSLock()
    private var runs: [String: Run] = [:]
    private var generation = 0

    /// The reads that run now are not joined any more.
    func outdate() { lock.lock(); generation += 1; lock.unlock() }

    /// The answer of the run for `key`, started with `work` when there is none. A cancelled caller
    /// leaves at once; the process ends only when nobody waits for it any more.
    func join(_ key: String, _ work: @escaping @Sendable () async throws -> Data) async throws -> Data {
        let id = UUID()
        let slot = Slot()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); cont.resume(throwing: CancellationError()); return }
                let k = "\(generation) \(key)"
                slot.key = k
                if runs[k] != nil {
                    runs[k]?.waiting[id] = cont
                } else {
                    let task = Task {
                        let result: Result<Data, Error>
                        do { result = .success(try await work()) } catch { result = .failure(error) }
                        // A run that was given up is gone already; a new one may sit under the key.
                        if !Task.isCancelled { self.answer(k, result) }
                    }
                    runs[k] = Run(task: task, waiting: [id: cont])
                }
                lock.unlock()
            }
        } onCancel: { self.leave(slot, id) }
    }

    /// The key a waiting caller sits under, for its cancel handler (read and written under the lock).
    private final class Slot: @unchecked Sendable { var key: String? }

    private func answer(_ k: String, _ result: Result<Data, Error>) {
        lock.lock(); let run = runs.removeValue(forKey: k); lock.unlock()
        for c in (run?.waiting ?? [:]).values { c.resume(with: result) }
    }

    private func leave(_ slot: Slot, _ id: UUID) {
        lock.lock()
        guard let k = slot.key, let c = runs[k]?.waiting.removeValue(forKey: id) else { lock.unlock(); return }
        var end: Task<Void, Never>?
        if runs[k]?.waiting.isEmpty == true { end = runs.removeValue(forKey: k)?.task }
        lock.unlock()
        end?.cancel()
        c.resume(throwing: CancellationError())
    }
}
