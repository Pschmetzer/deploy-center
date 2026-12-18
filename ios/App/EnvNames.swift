// Deploy Center for iPhone — The names of a project's environment variables, never their values (IDEEN-72 B43).
// The parsers take only the key, the targets and the change time out of the answer; the value is never read into a variable.

import Foundation

struct EnvName: Identifiable, Equatable {
    let name: String
    /// "production", "preview", "development" (Vercel); Render has one set for all.
    let targets: [String]
    let changed: Date?
    var id: String { name }

    static func vercel(_ json: Any) -> [EnvName] {
        let list = ((json as? JSON)?["envs"] as? [JSON]) ?? []
        return list.compactMap { e in
            guard let k = e.str("key") else { return nil }
            let t = (e["target"] as? [String]) ?? (e.str("target").map { [$0] } ?? [])
            return EnvName(name: k, targets: t.sorted(), changed: e.int("updatedAt").map { Date(timeIntervalSince1970: Double($0) / 1000) })
        }.sorted { $0.name < $1.name }
    }

    static func render(_ json: Any) -> [EnvName] {
        let list = (json as? [JSON]) ?? []
        return list.compactMap { e in (e["envVar"] as? JSON)?.str("key").map { EnvName(name: $0, targets: [], changed: nil) } }.sorted { $0.name < $1.name }
    }

    /// Names that exist for production but not for preview, or the other way round: a common reason for "works on preview".
    static func differences(_ all: [EnvName]) -> (productionOnly: [String], previewOnly: [String]) {
        let prod = Set(all.filter { $0.targets.contains("production") }.map(\.name))
        let prev = Set(all.filter { $0.targets.contains("preview") }.map(\.name))
        return (prod.subtracting(prev).sorted(), prev.subtracting(prod).sorted())
    }
}

extension Vercel {
    func envNames(_ p: PhoneProject) async throws -> [EnvName] {
        EnvName.vercel(try await http.get(t("/v10/projects/\(p.id)/env?decrypt=false")))
    }
}
extension Render {
    func envNames(_ p: PhoneProject) async throws -> [EnvName] {
        EnvName.render(try await http.get("/services/\(p.id)/env-vars?limit=100"))
    }
}
