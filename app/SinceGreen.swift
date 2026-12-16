// Deploy Center — which files changed since a project's last green deploy, for the error prompt: the commit from this
// Mac's history, the file list from the local checkout (`git diff --name-only`). No network, nothing is changed.

import Foundation

enum SinceGreen {
    nonisolated static func isSha(_ s: String) -> Bool { (7...64).contains(s.count) && s.allSatisfy(\.isHexDigit) }

    /// The commit of the project's newest live deploy that is not `head`; nil without one.
    nonisolated static func lastGreen(_ entries: [JournalEntry], name: String, repo: String?, head: String) -> String? {
        entries.filter { e in
            guard e.name == name, e.kind == .live, let s = e.sha, isSha(s) else { return false }
            if let r = e.repo, let repo, r.lowercased() != repo.lowercased() { return false }
            return !s.hasPrefix(head) && !head.hasPrefix(s)
        }.max { $0.at < $1.at }?.sha
    }

    /// The paths that differ between two commits of the checkout; empty when git does not know one of them.
    nonisolated static func changed(in path: String, from: String, to: String, timeout: TimeInterval = 5) -> [String] {
        guard isSha(from), isSha(to) else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", path, "diff", "--name-only", "--no-ext-diff", from, to, "--"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.environment = ["GIT_OPTIONAL_LOCKS": "0", "HOME": NSHomeDirectory()]
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return [] }
        // A checkout on a dead share would keep the reader waiting forever.
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            guard p.isRunning else { return }
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        done.wait()
        guard p.terminationStatus == 0 else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// Empty without a checkout of the repo or without an earlier live deploy. History and git are read
    /// off the main thread.
    @MainActor static func files(name: String, repo: String?, sha: String?) async -> [String] {
        guard let sha, isSha(sha), repo != nil,
              let path = LocalCheckout.path(for: repo, in: LocalCheckouts.shared.origins) else { return [] }
        return await Task.detached(priority: .userInitiated) {
            guard let from = lastGreen(Journal.load(limit: 500), name: name, repo: repo, head: sha) else { return [] }
            return changed(in: path, from: from, to: sha)
        }.value
    }
}
