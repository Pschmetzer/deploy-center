// Deploy Center — Commits a rollback took off production (rolled-back.json, lib/shafail.sh). "Tick all changed" and
// "Deploy all" leave a project whose newest commit is one of them unticked; ticking it yourself still deploys it.

import Foundation

enum RolledBack {
    static var url: URL { QuitApps.configDir.appendingPathComponent("rolled-back.json") }

    /// Whether `head` is a commit a rollback took off this project ("vercel/web": {sha: time}). Pure.
    nonisolated static func holds(_ data: Data?, platform: String, name: String, head: String?) -> Bool {
        guard let data, let head, let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let shas = all["\(platform)/\(name)"] as? [String: Any] else { return false }
        return shas.keys.contains { Item.sameCommit($0, head) }
    }
}
