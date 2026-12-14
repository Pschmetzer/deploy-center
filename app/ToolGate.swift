// Deploy Center — At most a few background reads at once (each one is a bash process, plus node). Lists go first, extras after.
// Only calls made with `background: true` wait here: deploys, rollbacks, cancels and everything a person
// starts never do, even with the same arguments. Nobody waits longer than `patience`.

import Foundation

final class ToolGate: @unchecked Sendable {
    static let shared = ToolGate(slots: 4)
    /// After this long a read runs without a slot: a hung one must not hold all the others back.
    static let patience: TimeInterval = 30

    private let lock = NSLock()
    private var free: Int
    private var waiting: [(id: UUID, rank: Int, continuation: CheckedContinuation<Bool, Error>)] = []

    init(slots: Int) { free = slots }

    /// The order among background reads (0 before 1), nil for arguments that never wait.
    static func rank(_ args: [String]) -> Int? {
        let first = args.first ?? "", second = args.dropFirst().first ?? ""
        if args.count == 2, second == "json", Platform.allCases.contains(where: { $0.cli == first }) { return 0 }
        switch first {
        case "costs", "triggers", "github-budget", "ledger": return 1
        case "config": return args == ["config", "--json"] ? 1 : nil
        case "scan", "guard", "autofix", "nightly", "tasks": return second == "status" ? 1 : nil
        case "sessions", "local-sessions": return second == "--json" ? 1 : nil
        case "control": return second == "list" ? 1 : nil
        default: return nil
        }
    }

    /// Waits for a slot: true holds one (call `release` after), false waited `limit` and holds none.
    /// A cancelled task leaves the line and throws; it holds no slot then.
    func acquire(rank: Int, limit: TimeInterval = ToolGate.patience) async throws -> Bool {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Bool, Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); c.resume(throwing: CancellationError()); return }
                if free > 0 { free -= 1; lock.unlock(); c.resume(returning: true); return }
                waiting.append((id: id, rank: rank, continuation: c))
                lock.unlock()
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { [weak self] in self?.leave(id)?.resume(returning: false) }
            }
        } onCancel: { leave(id)?.resume(throwing: CancellationError()) }
    }

    /// Takes a waiter out of the line; nil when it is gone already, so it is resumed only once.
    private func leave(_ id: UUID) -> CheckedContinuation<Bool, Error>? {
        lock.lock(); defer { lock.unlock() }
        guard let k = waiting.firstIndex(where: { $0.id == id }) else { return nil }
        return waiting.remove(at: k).continuation
    }

    /// Hands the slot to the first of the best rank, or frees it.
    func release() {
        lock.lock()
        guard let k = waiting.indices.min(by: { waiting[$0].rank < waiting[$1].rank }) else { free += 1; lock.unlock(); return }
        let c = waiting.remove(at: k).continuation
        lock.unlock()
        c.resume(returning: true)
    }
}
