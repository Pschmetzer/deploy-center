// Deploy Center — At most a few background reads at once (each one is a bash process, plus node). Lists go first, extras after.
// Deploys, rollbacks, cancels, status questions and everything a person starts never wait here.

import Foundation

final class ToolGate: @unchecked Sendable {
    static let shared = ToolGate(slots: 4)

    private let lock = NSLock()
    private var free: Int
    private var waiting: [(id: UUID, rank: Int, continuation: CheckedContinuation<Void, Error>)] = []

    init(slots: Int) { free = slots }

    /// The rank of a background read (0 before 1), nil for a call that never waits.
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

    /// Waits for a slot. A cancelled task leaves the line and throws; it holds no slot then.
    func acquire(rank: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); c.resume(throwing: CancellationError()); return }
                if free > 0 { free -= 1; lock.unlock(); c.resume(); return }
                waiting.append((id: id, rank: rank, continuation: c))
                lock.unlock()
            }
        } onCancel: { drop(id) }
    }

    private func drop(_ id: UUID) {
        lock.lock()
        guard let k = waiting.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        let c = waiting.remove(at: k).continuation
        lock.unlock()
        c.resume(throwing: CancellationError())
    }

    /// Hands the slot to the first of the best rank, or frees it.
    func release() {
        lock.lock()
        guard let k = waiting.indices.min(by: { waiting[$0].rank < waiting[$1].rank }) else { free += 1; lock.unlock(); return }
        let c = waiting.remove(at: k).continuation
        lock.unlock()
        c.resume()
    }
}
