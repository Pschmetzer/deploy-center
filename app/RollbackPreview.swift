// Deploy Center — the line under the "Roll back production?" question: which deploy the rollback goes back to
// (`deploys rollback <p> --dry-run --json`, which starts nothing). Read-only; the rollback itself stays a click.

import Foundation

enum RollbackPreview {
    struct Target: Decodable, Equatable {
        let id: String?
        let sha: String?
        let ageSeconds: Double?
    }
    struct Answer: Decodable, Equatable {
        let known: Bool?
        let target: Target?
    }

    /// The line to show, or nil when the host does not say ahead. Pure.
    static func line(_ data: Data?) -> String? {
        guard let data, let a = try? JSONDecoder().decode(Answer.self, from: data), a.known == true, let t = a.target else { return nil }
        var parts: [String] = []
        if let s = t.sha, s.count >= 7 { parts.append(L("commit \(s.prefix(7))", "Commit \(s.prefix(7))")) }
        if let id = t.id, !id.isEmpty { parts.append(L("deploy \(Demo.mask(id))", "Deploy \(Demo.mask(id))")) }
        if let age = t.ageSeconds, age >= 0 { parts.append(ageText(age)) }
        guard !parts.isEmpty else { return nil }
        return L("Goes back to: ", "Geht zurück auf: ") + parts.joined(separator: ", ")
    }

    static func ageText(_ s: Double) -> String {
        if s < 3600 { let m = max(1, Int(s / 60)); return L("\(m) min old", "\(m) Min. alt") }
        if s < 172_800 { let h = Int(s / 3600); return L("\(h) h old", "\(h) Std. alt") }
        let d = Int(s / 86_400); return L("\(d) days old", "\(d) Tage alt")
    }

    static func load(_ item: Item) async -> String? {
        line(try? await Tool.run(["rollback", "\(item.platform.cli):\(item.name)", "--dry-run", "--json"], timeout: 20))
    }
}
