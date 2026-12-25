// Deploy Center — The site checks after going live and while watching, kept small on this Mac
// (FEA-097): at most 300 answers per project, none older than 30 days. Uptime is read from them.

import Foundation

enum SiteLog {
    /// `code` and `ms`: what the site answered and how long it took; older entries have neither. `t` is the
    /// last answer of a check; `from` the first one, when answers were merged into it.
    struct Check: Codable, Equatable { let t: Double; let ok: Bool; var code: Int? = nil; var ms: Int? = nil; var from: Double? = nil }
    static let key = "siteChecks"
    /// Room for a long watch: checks of one burst (a few minutes, same answer) are merged, see `note`.
    static let keep = 1500
    private static let lock = NSLock()
    /// Answers closer than this with the same result are one check (a watch writes many).
    static let merge = 300.0
    /// A gap longer than this is "not watched", not "up".
    static let gapCap = 6.0 * 3600
    static let days = 30.0

    /// An answer that was fine counts as up; broken counts as down. "Unreachable" (this Mac
    /// offline) and "odd" (a 4xx, maybe a wrong path) are not the site's uptime and are not kept.
    static func note(_ project: String, up: Bool, at: Date = Date(), code: Int? = nil, ms: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        var list = load(project)
        let t = at.timeIntervalSince1970
        // The merged check keeps when its run began: a watch asks every minute, and hours of answers must not
        // count as one moment.
        if let last = list.last, last.ok == up, t - last.t < merge, t >= last.t { list[list.count - 1] = Check(t: t, ok: up, code: code, ms: ms, from: last.from ?? last.t) }
        else { list.append(Check(t: t, ok: up, code: code, ms: ms)) }
        if let d = try? JSONEncoder().encode(trim(list, now: at)) { UserDefaults.standard.set(d, forKey: key + "." + project) }
    }
    /// One value per project, so a check writes that project's list and not every list.
    /// Without one yet: its part of the single value older versions kept.
    static func load(_ project: String, _ d: UserDefaults = .standard) -> [Check] {
        if let own = d.data(forKey: key + "." + project) { return (try? JSONDecoder().decode([Check].self, from: own)) ?? [] }
        guard let all = d.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([String: [Check]].self, from: all))?[project] ?? []
    }
    static func checks(_ project: String, now: Date = Date()) -> [Check] { trim(load(project), now: now) }

    static func trim(_ list: [Check], now: Date = Date()) -> [Check] {
        let from = now.timeIntervalSince1970 - days * 86_400
        return list.filter { $0.t >= from }.suffix(keep).map { c in
            var c = c
            if let first = c.from, first < from { c.from = from }
            return c
        }
    }
    /// 95 of 100 answers came this fast or faster, in milliseconds; nil without a measured answer. Pure.
    static func p95(_ list: [Check]) -> Int? {
        let ms = list.compactMap { $0.ok ? $0.ms : nil }.sorted()
        return ms.isEmpty ? nil : ms[(ms.count * 95 + 99) / 100 - 1]
    }

    /// The share of time the site was up: each check counts for its own run and for the time until the next
    /// one (at most `gapCap`); a last check without a run as long as the gap before it. Ten quick checks after a
    /// deploy weigh ten seconds, not ten days. Nil without any check.
    static func uptime(_ list: [Check]) -> Double? {
        guard !list.isEmpty else { return nil }
        let l = list.sorted { $0.t < $1.t }
        var up = 0.0, total = 0.0, prev = 1.0
        for (i, c) in l.enumerated() {
            let run = max(c.t - (c.from ?? c.t), 0)
            let w: Double
            if i + 1 < l.count {
                let gap = min(max((l[i + 1].from ?? l[i + 1].t) - c.t, 0), gapCap)
                prev = max(gap, 1)
                w = run + gap
            } else {
                w = run > 0 ? run : prev
            }
            up += c.ok ? w : 0; total += w
        }
        return total > 0 ? up / total : Double(l.filter(\.ok).count) / Double(l.count)
    }
}
