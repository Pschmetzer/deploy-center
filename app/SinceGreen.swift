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
    nonisolated static func changed(in path: String, from: String, to: String) -> [String] {
        guard isSha(from), isSha(to) else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", path, "diff", "--name-only", "--no-ext-diff", from, to, "--"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        done.wait()
        guard p.terminationStatus == 0 else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// Empty off the main thread, without a checkout of the repo or without an earlier live deploy.
    static func files(name: String, repo: String?, sha: String?) -> [String] {
        guard let sha, isSha(sha), repo != nil, Thread.isMainThread else { return [] }
        let origins = MainActor.assumeIsolated { LocalCheckouts.shared.origins }
        guard let path = LocalCheckout.path(for: repo, in: origins),
              let from = lastGreen(Journal.load(limit: 500), name: name, repo: repo, head: sha) else { return [] }
        return changed(in: path, from: from, to: sha)
    }
}
