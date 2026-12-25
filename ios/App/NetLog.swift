// Deploy Center for iPhone — the network log: the last 200 calls of this app, kept in memory only, for the diagnosis and
// the settings (IDEEN-74 I665–I669, I739). Host, method, the path with every id replaced, status, duration, bytes; never
// a header, a query or a body, so no key, project name or commit text gets in. Foundation only: ios/Tests runs it.

import Foundation

struct NetCall: Equatable {
    var at: Date
    var method: String
    var host: String
    var path: String       // normalized: ids are ":id"
    var status: Int        // 0: no answer (the network error's kind is in `kind`)
    var ms: Int
    var bytes: Int
    var kind: String = ""  // NetGuard.Kind for a failed call
    var refresh: Int = 0   // the refresh it belongs to (0: none)
}

final class NetLog {
    static let shared = NetLog()
    static let capacity = 200

    private let lock = NSLock()
    private var items: [NetCall] = []
    private var refreshNo = 0

    /// Replaces each path segment that is an id by ":id": numbers, hex and hashes, UUIDs, ids with a provider prefix
    /// (prj_, dpl_, srv-, team_ …) and anything long with a digit. Names of projects and repos in a path (GitHub's
    /// /repos/<owner>/<repo>) become ":name". The query is dropped.
    static func normalize(_ path: String) -> String {
        let bare = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        var out: [String] = []
        var afterRepos = 0
        for seg in bare.split(separator: "/", omittingEmptySubsequences: false).map(String.init) {
            if afterRepos > 0 { out.append(seg.isEmpty ? seg : ":name"); afterRepos -= 1; continue }
            out.append(isID(seg) ? ":id" : seg)
            if seg == "repos" || seg == "orgs" || seg == "users" { afterRepos = seg == "repos" ? 2 : 1 }
        }
        return out.joined(separator: "/")
    }

    static func isID(_ s: String) -> Bool {
        if s.isEmpty { return false }
        if s.allSatisfy(\.isNumber) { return true }
        let lower = s.lowercased()
        if lower.count >= 7, lower.allSatisfy({ $0.isHexDigit }) { return true }
        if UUID(uuidString: s) != nil { return true }
        for p in ["prj_", "dpl_", "team_", "srv-", "crn-", "dep-", "evm-", "usr-", "tea-", "own-", "env_", "hook_", "icfg_"] where lower.hasPrefix(p) {
            return true
        }
        return s.count >= 16 && s.contains(where: \.isNumber)
    }

    /// A new refresh starts: the calls after this count toward it (I739).
    @discardableResult func beginRefresh() -> Int {
        lock.lock(); defer { lock.unlock() }
        refreshNo += 1
        return refreshNo
    }

    func note(method: String, url: URL?, status: Int, ms: Int, bytes: Int, kind: String = "", at: Date = Date()) {
        let call = NetCall(at: at, method: method.uppercased(), host: url?.host ?? "", path: Self.normalize(url?.path ?? ""),
                           status: status, ms: max(0, ms), bytes: max(0, bytes), kind: kind)
        lock.lock(); defer { lock.unlock() }
        var c = call; c.refresh = refreshNo
        items.append(c)
        if items.count > Self.capacity { items.removeFirst(items.count - Self.capacity) }
    }

    var calls: [NetCall] { lock.lock(); defer { lock.unlock() }; return items }

    /// The host behind the longest call since <since>, when that call took five seconds or more.
    static func slowest(_ calls: [NetCall], since: Date) -> (name: String, seconds: Int)? {
        let names = ["api.vercel.com": "Vercel", "api.render.com": "Render", "api.github.com": "GitHub"]
        guard let c = calls.filter({ $0.at >= since && names[$0.host] != nil }).max(by: { $0.ms < $1.ms }), c.ms >= 5000,
              let name = names[c.host] else { return nil }
        return (name, c.ms / 1000)
    }
    func removeAll() { lock.lock(); items = []; refreshNo = 0; lock.unlock() }

    // MARK: Summaries

    /// Bytes per host and day ("yyyy-MM-dd" in UTC), newest day first (I669: the mobile data budget).
    static func bytesPerHostAndDay(_ calls: [NetCall]) -> [(day: String, host: String, bytes: Int)] {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        var sums: [String: Int] = [:]
        for c in calls { sums[f.string(from: c.at) + "\t" + c.host, default: 0] += c.bytes }
        return sums.map { k, v in let p = k.split(separator: "\t", maxSplits: 1).map(String.init); return (p[0], p.count > 1 ? p[1] : "", v) }
            .sorted { $0.day != $1.day ? $0.day > $1.day : $0.host < $1.host }
    }

    /// Calls per refresh, the newest refreshes first (I739, I740: how many calls one refresh costs).
    static func callsPerRefresh(_ calls: [NetCall]) -> [Int] {
        var n: [Int: Int] = [:]
        for c in calls where c.refresh > 0 { n[c.refresh, default: 0] += 1 }
        return n.keys.sorted(by: >).map { n[$0] ?? 0 }
    }

    /// Failed calls by kind (I732), in NetGuard.Kind's order.
    static func failuresByKind(_ calls: [NetCall]) -> [(kind: String, count: Int)] {
        NetGuard.Kind.allCases.compactMap { k in
            let n = calls.filter { $0.kind == k.rawValue || (k == .http && $0.kind.isEmpty && $0.status >= 400) }.count
            return n > 0 ? (k.rawValue, n) : nil
        }
    }

    /// The lines for the diagnostic text (I668): counts and sizes, then the last calls, normalized. No ids, no names.
    static func report(_ calls: [NetCall], last: Int = 20) -> [String] {
        guard !calls.isEmpty else { return ["Network: no call since the app started"] }
        let total = calls.reduce(0) { $0 + $1.bytes }
        var lines = ["Network: \(calls.count) calls, \(Diagnostics.size(total, locale: Locale(identifier: "en_US_POSIX")))"]
        let per = callsPerRefresh(calls)
        if let newest = per.first { lines.append("Calls per refresh: \(newest) last, most \(per.max() ?? newest)") }
        let perDay = bytesPerHostAndDay(calls)
        if let day = perDay.first?.day {
            lines.append("Bytes \(day): " + perDay.filter { $0.day == day }.map { "\($0.host) \(Diagnostics.size($0.bytes, locale: Locale(identifier: "en_US_POSIX")))" }.joined(separator: ", "))
        }
        let fails = failuresByKind(calls)
        if !fails.isEmpty { lines.append("Failed: " + fails.map { "\($0.kind) \($0.count)" }.joined(separator: ", ")) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "HH:mm:ss"
        for c in calls.suffix(last) {
            lines.append("  \(f.string(from: c.at)) \(c.method) \(c.host)\(c.path) \(c.status == 0 ? c.kind : String(c.status)) \(c.ms) ms \(c.bytes) B")
        }
        return lines
    }
}
