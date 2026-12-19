// Deploy Center for iPhone — The names of a project's environment variables, never their values (IDEEN-72 B43).
// The parsers take only the key, the targets, the kind and the change time out of the answer; the value is never read into a variable.

import Foundation

struct EnvName: Identifiable, Equatable {
    let name: String
    /// "production", "preview", "development" (Vercel), "preview (feature-x)" for a preview variable of one branch;
    /// Render has one set for all.
    let targets: [String]
    let changed: Date?
    /// Vercel's kind of variable: "plain", "encrypted", "sensitive" or "system". Only the kind, never the value.
    var kind: String? = nil
    var id: String { name }

    /// Vercel lists a key once per target or branch it was saved for: here it is one row, its targets joined,
    /// the newest change and the most protected kind, so the list has no duplicate ids.
    static func vercel(_ json: Any) -> [EnvName] {
        let list = ((json as? JSON)?["envs"] as? [JSON]) ?? []
        var byName: [String: EnvName] = [:]
        for e in list {
            guard let k = e.str("key") else { continue }
            var t = (e["target"] as? [String]) ?? (e.str("target").map { [$0] } ?? [])
            if let b = e.str("gitBranch"), !b.isEmpty { t = t.map { $0 == "preview" ? "preview (\(b))" : $0 } }
            let changed = e.int("updatedAt").map { Date(timeIntervalSince1970: Double($0) / 1000) }
            let kind = e.str("type")
            if let old = byName[k] {
                byName[k] = EnvName(name: k, targets: Array(Set(old.targets + t)).sorted(), changed: [old.changed, changed].compactMap { $0 }.max(),
                                    kind: [old.kind, kind].compactMap { $0 }.max { rank($0) < rank($1) })
            } else {
                byName[k] = EnvName(name: k, targets: Array(Set(t)).sorted(), changed: changed, kind: kind)
            }
        }
        return byName.values.sorted { $0.name < $1.name }
    }

    private static func rank(_ kind: String) -> Int { ["plain", "system", "encrypted", "secret", "sensitive"].firstIndex(of: kind) ?? 0 }

    static func render(_ json: Any) -> [EnvName] {
        let list = (json as? [JSON]) ?? []
        return list.compactMap { e in (e["envVar"] as? JSON)?.str("key").map { EnvName(name: $0, targets: [], changed: nil) } }.sorted { $0.name < $1.name }
    }

    /// The cursor for Render's next page: a full page ends with one; a shorter page is the last.
    static func renderCursor(_ json: Any, limit: Int) -> String? {
        let list = (json as? [JSON]) ?? []
        guard list.count >= limit, let c = list.last?.str("cursor"), !c.isEmpty else { return nil }
        return c
    }

    /// "Production", "Preview", "Development", "Preview (feature-x)": the same words in both languages.
    static func targetLabel(_ target: String) -> String {
        guard let f = target.first else { return target }
        return f.uppercased() + target.dropFirst()
    }

    /// The kind as a short label; nil for plain variables and when it is not known.
    var kindLabel: String? {
        switch kind?.lowercased() {
        case "sensitive": return L("sensitive", "sensibel")
        case "encrypted", "secret": return L("encrypted", "verschlüsselt")
        case "system": return L("system", "System")
        default: return nil
        }
    }

    /// Names that exist for production but not for preview, or the other way round: a common reason for "works on preview".
    /// `developmentOnly`: set for development (`vercel dev`) but for neither of the others.
    static func differences(_ all: [EnvName]) -> (productionOnly: [String], previewOnly: [String], developmentOnly: [String]) {
        let prod = Set(all.filter { $0.targets.contains("production") }.map(\.name))
        let prev = Set(all.filter { $0.targets.contains("preview") }.map(\.name))
        let dev = Set(all.filter { $0.targets.contains("development") }.map(\.name))
        return (prod.subtracting(prev).sorted(), prev.subtracting(prod).sorted(), dev.subtracting(prod).subtracting(prev).sorted())
    }

    /// The differences as lines for the list: "Only in Production: A, B".
    static func differenceLines(_ all: [EnvName]) -> [String] {
        let d = differences(all)
        return [(d.productionOnly, L("Only in Production: ", "Nur in Production: ")), (d.previewOnly, L("Only in Preview: ", "Nur in Preview: ")),
                (d.developmentOnly, L("Only in Development: ", "Nur in Development: "))]
            .filter { !$0.0.isEmpty }.map { $0.1 + $0.0.joined(separator: ", ") }
    }

    /// A name that looks like a mistake: a space in it, lower and upper case mixed, or one letter away from another name.
    struct Suspicion: Equatable {
        enum Reason: Equatable { case space, mixedCase, nearDuplicate(of: String) }
        let name: String
        let reason: Reason
        var text: String {
            switch reason {
            case .space: return L("\(name) contains a space.", "\(name) enthält ein Leerzeichen.")
            case .mixedCase: return L("\(name) mixes upper and lower case.", "\(name) mischt Groß- und Kleinbuchstaben.")
            case .nearDuplicate(let o): return L("\(name) is almost \(o): a typo?", "\(name) ist fast \(o): ein Tippfehler?")
            }
        }
    }

    static func suspicious(_ all: [EnvName]) -> [Suspicion] {
        let names = Array(Set(all.map(\.name))).sorted()
        var out: [Suspicion] = []
        for (i, n) in names.enumerated() {
            if n.contains(where: \.isWhitespace) { out.append(.init(name: n, reason: .space)); continue }
            if n.contains(where: \.isLowercase) && n.contains(where: \.isUppercase) { out.append(.init(name: n, reason: .mixedCase)); continue }
            // One edit apart (a letter missing, added, changed or two swapped), and not only a number ("KEY_1", "KEY_2").
            if n.count >= 6, let o = names[..<i].first(where: { $0.count >= 6 && nearlyEqual($0, n) && $0.filter { !$0.isNumber } != n.filter { !$0.isNumber } }) {
                out.append(.init(name: n, reason: .nearDuplicate(of: o)))
            }
        }
        return out
    }

    /// At most one edit apart, an adjacent swap counting as one (optimal string alignment).
    static func nearlyEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard x != y, abs(x.count - y.count) <= 1 else { return false }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        if !x.isEmpty && !y.isEmpty {
            for i in 1...x.count {
                for j in 1...y.count {
                    let cost = x[i - 1] == y[j - 1] ? 0 : 1
                    d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                    if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
                }
            }
        }
        return d[x.count][y.count] <= 1
    }
}

extension Vercel {
    func envNames(_ p: PhoneProject) async throws -> [EnvName] {
        EnvName.vercel(try await http.get(t("/v10/projects/\(p.id)/env?decrypt=false")))
    }
}
extension Render {
    /// Render pages by 100: the following pages are read with the cursor of the last entry (at most 10 pages).
    func envNames(_ p: PhoneProject) async throws -> [EnvName] {
        var byName: [String: EnvName] = [:], cursor: String?
        for _ in 0..<10 {
            let q = cursor.map { "&cursor=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") } ?? ""
            let page = try await http.get("/services/\(p.id)/env-vars?limit=100" + q)
            for n in EnvName.render(page) { byName[n.name] = n }
            guard let c = EnvName.renderCursor(page, limit: 100) else { break }
            cursor = c
        }
        return byName.values.sorted { $0.name < $1.name }
    }
}
