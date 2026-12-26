// Deploy Center — the two questions of the first start ("Which hosts do you use? Do you use Claude?"), prefilled from what
// is found on this Mac (a Vercel CLI login, a Render key, the ~/.claude folder), and the three steps that follow from the
// answers. Pure logic (Foundation only); FirstStart.swift shows it, Settings > Help shows the steps again.

import Foundation

enum FirstStartPlan {
    /// The saved answer to "Do you use Claude?". Absent: the questions were never answered.
    static let claudeKey = "firstStartClaude"

    static func claudeFound(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path, isDirectory: &dir) && dir.boolValue
    }

    /// The hosts ticked before the person touches anything: the ones a login or key was found for, plus any switched on
    /// by hand (more than the built-in Vercel and Render). Nothing found: what is switched on now.
    static func prefill(found: Set<String>, enabled: Set<String>) -> Set<String> {
        let mine = found.union(enabled.subtracting(["vercel", "render"]))
        return mine.isEmpty ? enabled : mine
    }

    /// What `deploys providers enable|disable` has to be run for; hosts already as answered are left alone.
    static func changes(all: [(id: String, on: Bool)], picked: Set<String>) -> [(id: String, on: Bool)] {
        all.filter { $0.on != picked.contains($0.id) }.map { (id: $0.id, on: !$0.on) }
    }

    struct Step: Equatable, Identifiable {
        let id: String
        let title: String
        let done: Bool
    }

    /// The personal three steps: connect the hosts that are used, switch auto-deploy off, then (with Claude) autofix or
    /// (without) the guard. `autoOn` is nil while the lists are not read; unknown is never "done".
    static func steps(hosts: [(label: String, connected: Bool)], autoOn: Int?, claude: Bool, autofixOn: Bool, guardOn: Bool) -> [Step] {
        let names = hosts.map(\.label).joined(separator: ", ")
        let connected = !hosts.isEmpty && hosts.allSatisfy(\.connected)
        return [
            Step(id: "connect", title: hosts.isEmpty ? L("Connect a host", "Einen Anbieter verbinden")
                                                      : L("Connect \(names)", "\(names) verbinden"), done: connected),
            Step(id: "autodeploy", title: L("Turn off auto-deploy where a push need not build", "Auto-Deploy dort ausschalten, wo ein Push nicht bauen muss"),
                 done: connected && autoOn == 0),
            claude ? Step(id: "autofix", title: L("Let Claude fix failed builds (autofix)", "Claude fehlgeschlagene Builds reparieren lassen (Autofix)"), done: autofixOn)
                   : Step(id: "guard", title: L("Keep auto-deploy off with the guard", "Auto-Deploy mit dem Wächter aus halten"), done: guardOn),
        ]
    }
}
