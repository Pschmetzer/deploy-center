import AppKit
import Foundation

/// Sharing one Daily Task with someone: "Share" copies `deploys tasks export <task>` (its blocks, schedule and model;
/// never an account, routine, token or the repo), "Paste a shared task …" hands the clipboard to `deploys tasks import -`.
/// The imported task comes in off. The CLI refuses a block that looks like it holds a secret, both ways.
enum TaskShare {
    struct Pasted: Equatable {
        let text: String
        let blocks: Int
        let taskName: String?
        /// The file names no repo for its task: the user names one before the import.
        let needsRepo: Bool
    }

    /// What the clipboard holds, when it is a shared task (or blocks); nil for anything else.
    static func parse(_ text: String) -> Pasted? {
        guard let data = text.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              o["kind"] as? String == "deploy-center-tasks" else { return nil }
        let blocks = (o["blocks"] as? [Any])?.count ?? 0
        let task = o["task"] as? [String: Any]
        let repo = (task?["repo"] as? String) ?? ""
        return Pasted(text: text, blocks: blocks, taskName: task.map { ($0["name"] as? String) ?? "" },
                      needsRepo: task != nil && repo.isEmpty)
    }

    /// owner/name, as tasks.json wants it.
    static func validRepo(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
    }

    /// The arguments for the import of `p` with the repo the user typed.
    static func importArgs(_ p: Pasted, repo: String) -> [String] {
        let r = repo.trimmingCharacters(in: .whitespaces)
        return ["tasks", "import", "-"] + (r.isEmpty ? [] : ["--repo", r])
    }

    static func summary(_ p: Pasted) -> String {
        if let n = p.taskName {
            return L("The task “\(n)” and \(p.blocks) block(s). It comes in switched off.",
                     "Die Aufgabe „\(n)“ und \(p.blocks) Baustein(e). Sie kommt ausgeschaltet an.")
        }
        return L("\(p.blocks) block(s), no task.", "\(p.blocks) Baustein(e), keine Aufgabe.")
    }

    static func clipboard() -> Pasted? {
        NSPasteboard.general.string(forType: .string).flatMap(parse)
    }
}
