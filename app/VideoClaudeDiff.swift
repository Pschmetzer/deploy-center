// Deploy Center — what differs between two cuts (two edit_decisions.json), for the video editor: a file Claude changed,
// or a variant beside the cut. Also the names such files get. No views and no files here, so the tests can check it.

import Foundation

struct CutChange: Equatable {
    enum Kind: Equatable { case added, removed, moved, trimmed, speed, changed }
    let kind: Kind
    /// The clip's id, or the name of the field.
    let name: String
    var before = ""
    var after = ""

    var title: String {
        switch kind {
        case .added: L("Added", "Neu")
        case .removed: L("Removed", "Entfernt")
        case .moved: L("Moved", "Verschoben")
        case .trimmed: L("Trimmed", "Getrimmt")
        case .speed: L("Speed", "Tempo")
        case .changed: L("Changed", "Geändert")
        }
    }
    var line: String {
        let values = [before, after].filter { !$0.isEmpty }.joined(separator: " → ")
        return "\(title): \(name)" + (values.isEmpty ? "" : "  (\(values))")
    }
}

enum CutDiff {
    /// A file as a cut; nil for anything else, a half written file included.
    static func parse(_ data: Data) -> [String: Any]? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["cuts"] is [[String: Any]] else { return nil }
        return o
    }

    static func changes(_ old: [String: Any], _ new: [String: Any]) -> [CutChange] {
        let a = old["cuts"] as? [[String: Any]] ?? [], b = new["cuts"] as? [[String: Any]] ?? []
        let ka = keys(a), kb = keys(b)
        let was = Dictionary(uniqueKeysWithValues: ka.enumerated().map { ($0.element, $0.offset) })
        let stays = Set(kb)
        var out: [CutChange] = []
        for (i, k) in ka.enumerated() where !stays.contains(k) { out.append(CutChange(kind: .removed, name: name(a[i]), before: span(a[i]))) }
        // Of the clips both have, the longest run still in its old order stayed; the others moved.
        let order = kb.compactMap { was[$0] }
        let kept = longestRising(order)
        for (j, k) in kb.enumerated() {
            guard let i = was[k] else { out.append(CutChange(kind: .added, name: name(b[j]), after: span(b[j]))); continue }
            let x = a[i], y = b[j], n = name(y)
            if !kept.contains(i) { out.append(CutChange(kind: .moved, name: n, before: place(i), after: place(j))) }
            if abs(number(x["in_seconds"]) - number(y["in_seconds"])) >= 0.005 || abs(number(x["out_seconds"]) - number(y["out_seconds"])) >= 0.005 {
                out.append(CutChange(kind: .trimmed, name: n, before: span(x), after: span(y)))
            }
            if abs(speed(x) - speed(y)) >= 0.005 { out.append(CutChange(kind: .speed, name: n, before: times(speed(x)), after: times(speed(y)))) }
            let timing: Set<String> = ["in_seconds", "out_seconds", "speed"]
            for f in Set(x.keys).union(y.keys).subtracting(timing).sorted() where !same(x[f], y[f]) {
                out.append(CutChange(kind: .changed, name: "\(n) · \(f)", before: short(x[f]), after: short(y[f])))
            }
        }
        // Everything beside the clips: subtitles, music, markers, title …
        for f in Set(old.keys).union(new.keys).subtracting(["cuts"]).sorted() where !same(old[f], new[f]) {
            if let x = fields(old[f]), let y = fields(new[f]) {
                for g in Set(x.keys).union(y.keys).sorted() where !same(x[g], y[g]) {
                    out.append(CutChange(kind: .changed, name: "\(f).\(g)", before: short(x[g]), after: short(y[g])))
                }
            } else {
                out.append(CutChange(kind: .changed, name: f, before: short(old[f]), after: short(new[f])))
            }
        }
        return out
    }

    /// An object's fields, none when it is not there; nil for any other value.
    private static func fields(_ v: Any?) -> [String: Any]? {
        guard let v else { return [:] }
        return v as? [String: Any]
    }

    /// One key per clip: its id (else its source), and which of those with the same one it is.
    private static func keys(_ cuts: [[String: Any]]) -> [String] {
        var seen: [String: Int] = [:]
        return cuts.map { c in
            let n = name(c)
            seen[n, default: 0] += 1
            return "\(seen[n] ?? 1)\n\(n)"
        }
    }

    /// The values of the longest rising part of `a` (all of them different).
    private static func longestRising(_ a: [Int]) -> Set<Int> {
        var best: [[Int]] = []
        for x in a {
            let head = best.filter { ($0.last ?? 0) < x }.max { $0.count < $1.count } ?? []
            best.append(head + [x])
        }
        return Set(best.max { $0.count < $1.count } ?? [])
    }

    private static func name(_ c: [String: Any]) -> String {
        if let id = c["id"] as? String, !id.isEmpty { return id }
        return ((c["source"] as? String ?? "?") as NSString).lastPathComponent
    }
    private static func number(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
    private static func speed(_ c: [String: Any]) -> Double { let s = number(c["speed"]); return s > 0 ? s : 1 }
    private static func span(_ c: [String: Any]) -> String { String(format: "%.2f–%.2f s", number(c["in_seconds"]), number(c["out_seconds"])) }
    private static func times(_ s: Double) -> String { String(format: "%g×", s) }
    private static func place(_ i: Int) -> String { L("place \(i + 1)", "Stelle \(i + 1)") }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (.none, .none): true
        case let (x?, y?): NSArray(object: x).isEqual(to: [y])
        default: false
        }
    }
    private static func short(_ v: Any?) -> String {
        switch v {
        case .none: return "–"
        case let s as String: return s.count > 60 ? String(s.prefix(60)) + "…" : s
        case let n as NSNumber: return n.stringValue
        case let list as [Any]: return L("\(list.count) entries", "\(list.count) Einträge")
        default: return "{…}"
        }
    }
}

enum CutFiles {
    /// The files "edit_decisions-….json" beside "edit_decisions.json".
    static func variants(of file: String, in names: [String]) -> [String] {
        let head = (file as NSString).deletingPathExtension + "-"
        return names.filter { $0.hasPrefix(head) && $0.hasSuffix(".json") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// "edit_decisions-mine.json" beside "edit_decisions.json", or with a number when `taken` has it.
    static func free(_ file: String, _ suffix: String, taken: [String]) -> String {
        let base = (file as NSString).deletingPathExtension + "-" + suffix
        let used = Set(taken.map { $0.lowercased() })
        var name = base + ".json", n = 2
        while used.contains(name.lowercased()) { name = "\(base)-\(n).json"; n += 1 }
        return name
    }
}
